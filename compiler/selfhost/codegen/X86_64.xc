// X86_64.xc — the IR, as x86-64 assembly (System V and Win64).
// =========================================================================
//
// self-hosting M16. The port of XTX86_64Backend. Fourth back end after the
// A9's (M9), the host's (M14) and the Atari ST's (M15), and the one that
// covers TWO targets: the same instruction selection serves System V AMD64
// (Linux, `-A x86_64`) and Win64 (`-A win64`), which differ only in the
// calling convention — four integer argument registers rather than six, one
// positional file shared by integers and floats, a mandatory 32-byte shadow
// space below every call's stack arguments, and a hidden sret pointer in rcx.
//
// The oracle is `xtcg-x86_64 -O0` (and `xtcg-win64 -O0`) over the same IR,
// byte for byte; `selfhost/tools/x86-diff.sh` is the harness.
//
// Intel syntax, so the musl cross-clang assembler and ld.lld turn the .s into
// a static ELF. That makes one thing this port has to get right that no
// earlier one did: a symbol whose name collides with a REGISTER or an operand
// keyword has to be renamed, because in Intel syntax a bare `ax` is a register
// and not a label.
//
// An opcode this slice does not emit yet is recorded BY NAME and the whole file
// refused (exit 3). A back end that quietly skipped an instruction would emit
// assembly that assembles cleanly and computes the wrong thing, which is the
// one failure this harness exists to prevent.

#import "Foundation.xc"
#import "Stdio.xc"
#import "Process.xc"
#import <Ir>
#import "IrDefs.xc"
#import <CgCommon>
#import <Homing>
#import <SortStable>

// C/C++ input (the driver sets it): after each prologue, where the frame keeps
// rbp, the return address and each callee-saved register, as `.xc_saves`,
// from which the assembler and the object writer build the unwind tables a
// C++ exception reads through xcc's functions (arm64: arm64SetEhTables). Off,
// the assembly is byte for byte as before.
bool gX86EhTables;
void x86SetEhTables(bool on) { gX86EhTables = on; }

class X86_64
    {
    IRModule* _m;
    // The module's symbols by name (the first of each) and the names of the
    // functions it defines, for the per-call lookups below (#331). Rebuilt
    // whenever the module or its symbol or function count has changed, and
    // after the emitter renames a SIMD dispatcher's body to `name$base`.
    Map* _symByName;
    Map* _funcDefined;
    IRModule* _symIdxFor;
    u32 _symIdxSyms;
    u32 _symIdxFuncs;
    // Thread-safe ARC (private:docs/Design/threading.md §4.1): a LOCK-prefixed refcount
    // update, on exactly when the module spawns a thread.
    bool _atomicArc;
    bool _classArena;   // glibc: arena pointers below 0x70000000 (#636 3b)
    // -fthread-safe-arc / -fno-thread-safe-arc: 1 forces atomic refcounts, 0
    // forces plain ones, -1 (the default) leaves the per-module decision above.
    i32 _arcOverride;
    IRFunc* _fn;
    String* _out;
    String* _edgeStubs; // a function's out-of-line edge stubs, after its last block
    bool _win64; // the Win64 ABI rather than System V
    u32 _cpFar;  // peepholeCopyProp: the furthest line the current candidate's scans read
    Array* _simdNames; // dispatched functions (-msimd=auto), in emission order
    Array* _kernelBodies; // the matrix kernels' per-tier bodies, for the table
    bool _failed;
    String* _why;
    Array* _missing;

    void init(void)
        {
        _out = new String();
        _missing = new Array();
        _failed = false;
        _arcOverride = (i32)-1;
        _win64 = false;
        _simdNames = new Array();
        _canary = false;
        _canaryN = (u32)0;
        _scrubN = (u32)0;
        _fiN = (u32)0;
        }

    void setWin64(bool v)
        {
        _win64 = v;
        }

    // A glibc (dynamic) program's class arrays come from an arena at
    // 0x10000000-0x70000000 (#636 3b): the small-pointer test becomes an
    // arena-or-small test, at no cost, and its stub tells them apart.
    void setClassArena(bool v)
        {
        _classArena = v;
        }

    void setThreadSafeArcOverride(i32 mode)
        {
        _arcOverride = mode;
        }

    // The whole build runs only on CPUs with FMA (-mavx2, -msimd=avx512):
    // every function may fuse what the IR marks `contract`, not only the
    // avx2/avx512 copies of a dispatching build.
    void setBuildFma(bool v)
        {
        _buildFma = v;
        }

    // The whole build runs only on AVX-512 CPUs (-march=x86-64-v4): every
    // function may use its instructions, not only the avx512 copies.
    void setBuildAvx512(bool v)
        {
        _buildAvx512 = v;
        }

    bool failed(void)
        {
        return _failed;
        }
    String* why(void)
        {
        return _why;
        }
    Array* missing(void)
        {
        return _missing;
        }

    void unsupported(String* op)
        {
        _failed = true;
        if (_why == (String*)0)
            _why = op;
        for (u32 i = (u32)0; i < _missing.count(); i = i + (u32)1)
            if (((String*)_missing.get(i)).equals(op))
                return;
        _missing.add((Object*)op);
        }

    // ── Symbol names ─────────────────────────────────────────────────────
    //
    // In Intel syntax a bare `ax`, `si` or `r12` IS a register, and `byte` or
    // `ptr` is an operand keyword — so a program symbol spelled like one has to
    // be renamed, or the assembler reads the label as an instruction operand.
    // The suffix is `$x`, which no source identifier can produce.
    Array* _reservedNames;

    void buildReserved(void)
        {
        if (_reservedNames != (Array*)0)
            return;
        _reservedNames = new Array();
        addWords("flags eflags rflags ip eip rip cs ds es fs gs ss st");
        addWords("byte word dword qword xmmword ptr offset short near far flat");
        // Intel-syntax OPERATORS: `call eq` reads as the operator, not the
        // symbol (bug 589).
        addWords("eq ne lt le gt ge mod shl shr and or xor not");
        addWords("al ah ax eax rax bl bh bx ebx rbx cl ch cx ecx rcx dl dh dx edx rdx");
        addWords("si esi rsi sil di edi rdi dil sp esp rsp spl bp ebp rbp bpl");
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            {
            String* base = String.withCString("r");
            base.appendFormat("%lu", i);
            _reservedNames.add((Object*)base);
            addSuffixed(base, "d");
            addSuffixed(base, "w");
            addSuffixed(base, "b");
            String* x = String.withCString("xmm");
            x.appendFormat("%lu", i);
            _reservedNames.add((Object*)x);
            }
        }

    void addSuffixed(String* base, string sfx)
        {
        String* s = String.withCString(base.cString());
        s.appendCString(sfx);
        _reservedNames.add((Object*)s);
        }

    void addWords(string list)
        {
        Array* parts = String.withCString(list).splitOnByte((u8)' ');
        for (u32 i = (u32)0; i < parts.count(); i = i + (u32)1)
            _reservedNames.add(parts.get(i));
        }

    String* safeSym(String* n)
        {
        if (n == (String*)0 || n.byteLength() == (u32)0)
            return n;
        buildReserved();
        String* lower = String.withCString("");
        for (u32 i = (u32)0; i < n.byteLength(); i = i + (u32)1)
            {
            u8 c = n.byteAt(i);
            lower.appendByte(c >= (u8)'A' && c <= (u8)'Z' ? (u8)(c + (u8)32) : c);
            }
        for (u32 i = (u32)0; i < _reservedNames.count(); i = i + (u32)1)
            if (((String*)_reservedNames.get(i)).equals(lower))
                {
                String* o = String.withCString(n.cString());
                o.appendCString("$x");
                return o;
                }
        return n;
        }

    // ── Type sizing, x86-64 native ───────────────────────────────────────
    static bool isPtrTy(String* t)
        {
        return IRType.isPtr(t);
        }

    static bool isAggTy(String* t)
        {
        return IRType.isAgg(t);
        }

    static bool isMemTy(String* t)
        {
        return IRType.is(t, tyMem);
        }

    static bool isVecTy(String* t)
        {
        return IRType.isVec(t);
        }

    // A 32-byte vector type: Vec(T, 32).
    static bool isWideVecTy(String* t)
        {
        return isVecTy(t) && t.hasSuffix(String.withCString(", 32)"));
        }

    // A 64-byte vector type: Vec(T, 64), under -mavx512.
    static bool isWide512VecTy(String* t)
        {
        return isVecTy(t) && t.hasSuffix(String.withCString(", 64)"));
        }

    static bool isYmm(String* r)
        {
        return r != (String*)0 && r.hasPrefix(String.withCString("ymm"));
        }

    static bool isZmm(String* r)
        {
        return r != (String*)0 && r.hasPrefix(String.withCString("zmm"));
        }

    // The ymm name of a zmm register: its low 256 bits.
    static String* lowYmm(String* r)
        {
        String* y = String.withCString("y");
        y.append(r.substringFromByte((u32)1));
        return y;
        }

    // The xmm name of a ymm register: its low 128 bits.
    static String* lowHalf(String* r)
        {
        String* x = String.withCString("x");
        x.append(r.substringFromByte((u32)1));
        return x;
        }

    // A vector register's number: `zmm17` -> 17.
    static u32 vregNum(String* r)
        {
        u32 v = (u32)0;
        for (u32 i = (u32)3; i < r.byteLength(); i = i + (u32)1)
            {
            u8 c = r.byteAt(i);
            if (c < (u8)48 || c > (u8)57) break;
            v = v * (u32)10 + (u32)(c - (u8)48);
            }
        return v;
        }

    static bool isSignedTy(String* t)
        {
        if (t == (String*)0)
            return false;
        return IRType.is(t, tyI8) || IRType.is(t, tyI16) || IRType.is(t, tyI32);
        }

    // The IR's own width for a scalar leaf.
    static u32 irWidth(String* t)
        {
        u32 w = IRType.bytes(t);
        if (w != 0)
            return w;
        // A vector is 128 bits — one xmm register — and the reference's
        // XTIRType.byteWidth says so. This table had no row for it, so a
        // Vec(U8) fell to 0, took the 8-byte minimum slot, and every value
        // after it in a vectorised function sat 8 bytes higher than the
        // reference's: 153 files at -O3, all differing by 134 lines, all one
        // `Data$withBytes` (bug 090). A 16-byte value in an 8-byte slot is
        // also a corruption waiting for the first spill. Under -mavx2 a
        // Vec(T, 32) is one ymm register, 32 bytes, and its slot follows.
        if (IRType.isVec(t))
            return isWide512VecTy(t) ? (u32)64 : (isWideVecTy(t) ? (u32)32 : (u32)16);
        return 0;
        }

    // The width a branch or select condition is tested at: 8 for a pointer or
    // a 64-bit integer, else 4. A condition is true when ANY of its bits is
    // set, so `test eax, eax` read an i64 of 1 << 32, or a pointer whose low
    // 32 bits are zero, as false (bug 293).
    static u32 condWidth(IROperand* op)
        {
        if (op.kind() == (u8)OPK_USE)
            return (op.val() != (IRValue*)0 && widthOfValue(op.val()) >= (u32)8) ? (u32)8 : (u32)4;
        if (op.kind() == (u8)OPK_IMMI && op.ty() != (String*)0)
            return (isPtrTy(op.ty()) || irWidth(op.ty()) >= (u32)8) ? (u32)8 : (u32)4;
        return (u32)4;
        }

    // The width a value loads and stores at: its own, clamped to 1..8. A
    // pointer's IR width is 0 here, so the default of 8 covers it.
    static u32 widthOfValue(IRValue* v)
        {
        if (v == (IRValue*)0)
            return (u32)8;
        u32 w = irWidth(v.ty());
        if (w == (u32)0)
            w = (u32)8;
        if (w > (u32)8)
            w = (u32)8;
        return w;
        }

    // The width THIS target lays a FIELD out as. The shared layout sizes fields
    // with the front end's widths, where a pointer is 2 bytes; storing a 64-bit
    // host pointer into a 2-byte ivar truncates it and clobbers the next field.
    // So the back end owns its own widths — the other half of the type-width
    // invariant.
    u32 fieldWidth(String* t)
        {
        if (t == (String*)0)
            return (u32)0;
        if (isPtrTy(t))
            return (u32)8;
        if (isAggTy(t))
            return aggSize(layoutOf(t));
        if (isMemTy(t) || IRType.is(t, tyVoid))
            return (u32)0;
        return irWidth(t);
        }

    // A global's storage in 64 bits: an array global may pass 4 GB (#646).
    // Everything else sizes with fieldWidth, which is the same below 4 GB.
    u64 fieldWidth64(String* t)
        {
        if (t != (String*)0 && isAggTy(t))
            {
            IRLayout* l = layoutOf(t);
            if (l != (IRLayout*)0 && l.isArray())
                {
                u64 a = l.elemCount64() * (u64)fieldWidth(l.elemType());
                return a < l.size64() ? l.size64() : a;
                }
            if (l != (IRLayout*)0 && l.size64() > (u64)aggSize(l))
                return l.size64();
            }
        return (u64)fieldWidth(t);
        }

    u32 aggSize(IRLayout* l)
        {
        if (l == (IRLayout*)0)
            return (u32)0;
        if (l.isArray())
            {
            u32 a = l.elemCount() * fieldWidth(l.elemType());
            return a < l.size() ? l.size() : a;
            }
        u32 total = (u32)0;
        for (u32 i = (u32)0; i < l.fieldCount(); i = i + (u32)1)
            total = total + fieldWidth(l.typeAt(i));
        // Never below the declared size: a field-less byte buffer carries its
        // count there and has nothing to sum.
        if (total < l.size())
            total = l.size();
        return total;
        }

    // The RECORDED layout offset (blewit #5): the front end lays fields out
    // once — naturally aligned per target — and every backend reads the same
    // offsets. Widths still size the loads/stores; they no longer place fields.
    u32 fieldOffset(IRLayout* l, u32 idx)
        {
        if (l == (IRLayout*)0 || idx >= l.fieldCount())
            return aggSize(l);
        return l.offsetAt(idx);
        }

    // A value's frame footprint: its full native size — an aggregate gets its
    // whole extent, so AddrOf of a pinned local addresses real storage —
    // rounded up to 8.
    u32 slotSizeOf(IRValue* v)
        {
        String* t = v.ty();
        u32 w = isAggTy(t) ? aggSize(layoutOf(t)) : irWidth(t);
        if (w < (u32)8)
            w = (u32)8;
        return (w + (u32)7) & ~(u32)7;
        }

    static String* pointeeOf(String* t)
        {
        if (!isPtrTy(t))
            return (String*)0;
        u32 depth = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1)
            {
            u8 c = t.byteAt(i);
            if (c == (u8)'(')
                depth = depth + (u32)1;
            else if (c == (u8)')')
                {
                if (depth == (u32)0)
                    return t.substringBytes((u32)4, i - (u32)4);
                depth = depth - (u32)1;
                }
            else if (c == (u8)',' && depth == (u32)0)
                return t.substringBytes((u32)4, i - (u32)4);
            }
        return (String*)0;
        }

    IRLayout* layoutOf(String* t)
        {
        if (!isAggTy(t))
            return (IRLayout*)0;
        u32 n = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1)
            {
            u8 c = t.byteAt(i);
            if (c == (u8)')')
                break;
            if (c < (u8)'0' || c > (u8)'9')
                return (IRLayout*)0;
            n = n * (u32)10 + (u32)(c - (u8)'0');
            }
        if (_m == (IRModule*)0 || n >= _m.layouts().count())
            return (IRLayout*)0;
        return (IRLayout*)_m.layouts().get(n);
        }

    // ── Register naming ──────────────────────────────────────────────────
    //
    // The scratch bases a/c/d, viewed at a byte width.
    static String* reg(u8 base, u32 w)
        {
        if (base == (u8)'a')
            return String.withCString(w == (u32)1 ? "al" : (w == (u32)2 ? "ax" : (w == (u32)4 ? "eax" : "rax")));
        if (base == (u8)'c')
            return String.withCString(w == (u32)1 ? "cl" : (w == (u32)2 ? "cx" : (w == (u32)4 ? "ecx" : "rcx")));
        if (base == (u8)'d')
            return String.withCString(w == (u32)1 ? "dl" : (w == (u32)2 ? "dx" : (w == (u32)4 ? "edx" : "rdx")));
        return String.withCString("rax");
        }

    // A named 64-bit home register at a width. The r8-r15 names take a width
    // SUFFIX (r8d/r8w/r8b); the eight legacy registers each spell their views
    // differently, and rsi/rdi/rbp/rsp have no 8-bit view at all before REX
    // (sil/dil/bpl/spl). A table beats three special cases: "rdid" is accepted
    // by nothing, and the in-house assembler refused it loudly the moment rdi
    // entered a register pool.
    static String* regView(String* r64, u32 w)
        {
        u32 k = w == (u32)1 ? (u32)0 : (w == (u32)2 ? (u32)1 : (w == (u32)4 ? (u32)2 : (u32)3));
        if (r64.equals(String.withCString("rax")))
            return String.withCString(k == (u32)0 ? "al" : (k == (u32)1 ? "ax" : (k == (u32)2 ? "eax" : "rax")));
        if (r64.equals(String.withCString("rbx")))
            return String.withCString(k == (u32)0 ? "bl" : (k == (u32)1 ? "bx" : (k == (u32)2 ? "ebx" : "rbx")));
        if (r64.equals(String.withCString("rcx")))
            return String.withCString(k == (u32)0 ? "cl" : (k == (u32)1 ? "cx" : (k == (u32)2 ? "ecx" : "rcx")));
        if (r64.equals(String.withCString("rdx")))
            return String.withCString(k == (u32)0 ? "dl" : (k == (u32)1 ? "dx" : (k == (u32)2 ? "edx" : "rdx")));
        if (r64.equals(String.withCString("rsi")))
            return String.withCString(k == (u32)0 ? "sil" : (k == (u32)1 ? "si" : (k == (u32)2 ? "esi" : "rsi")));
        if (r64.equals(String.withCString("rdi")))
            return String.withCString(k == (u32)0 ? "dil" : (k == (u32)1 ? "di" : (k == (u32)2 ? "edi" : "rdi")));
        if (r64.equals(String.withCString("rbp")))
            return String.withCString(k == (u32)0 ? "bpl" : (k == (u32)1 ? "bp" : (k == (u32)2 ? "ebp" : "rbp")));
        if (r64.equals(String.withCString("rsp")))
            return String.withCString(k == (u32)0 ? "spl" : (k == (u32)1 ? "sp" : (k == (u32)2 ? "esp" : "rsp")));
        String* o = String.withCString(r64.cString());
        if (w == (u32)1)
            o.appendCString("b");
        else if (w == (u32)2)
            o.appendCString("w");
        else if (w == (u32)4)
            o.appendCString("d");
        return o;
        }

    static String* sizeKw(u32 w)
        {
        if (w == (u32)1)
            return String.withCString("byte ptr");
        if (w == (u32)2)
            return String.withCString("word ptr");
        if (w == (u32)4)
            return String.withCString("dword ptr");
        return String.withCString("qword ptr");
        }

    // ── Entry point ──────────────────────────────────────────────────────
    String* assembly(IRModule* m)
        {
        _m = m;
        _atomicArc = _arcOverride >= (i32)0 ? _arcOverride != (i32)0 : CgCommon.arcAtomic(m, false);
        _out = new String();
        _out.appendCString("\t.intel_syntax noprefix\n\t.text\n");
        // Runtime SIMD dispatch (-msimd=auto), as the reference: a dispatched
        // function's NAME is a stub that jumps through its slot and its body is
        // `<name>$base`; the slots start at the base bodies.
        _simdNames = new Array();
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            if (fn.blocks().count() == (u32)0)
                continue; // an external prototype
            if (fn.simdDispatch())
                {
                String* nm = fn.name();
                String* sn = safeSym(nm);
                if (_win64)
                    _out.appendFormat("\t.globl\t%s\n%s:\n", sn.cString(), sn.cString());
                else
                    _out.appendFormat("\t.globl\t%s\n\t.type\t%s, @function\n%s:\n",
                                      sn.cString(), sn.cString(), sn.cString());
                _out.appendFormat("\tjmp\tqword ptr [rip + __simd_%s]\n", nm.cString());
                _simdNames.add((Object*)nm);
                String* bn = String.withString(nm);
                bn.appendCString("$base");
                fn.setName(bn);
                _symIdxFor = (IRModule*)0; // a function's name changed: symNamed rebuilds
                }
            // Each function is peepholed in ISOLATION: slot offsets are
            // per-function, and the scan reasons about a straight-line region.
            String* module = _out;
            _out = new String();
            emitFunction(fn);
            // peepholeLea again after the tail copies: a copied block that starts
            // with `mov r, r` can land after a 32-bit write of r, which the first
            // pass never saw side by side.
            // An inline-asm body is the user's, and an atomic's is bracketed the
            // same way: out of the peepholes' sight.
            String* emitted = _out;
            bool hasAsm = emitted.contains(String.withCString("\t# inline asm\n"));
            Array* asmBodies = new Array();
            Array* fl = emitted.splitOnByte((u8)'\n');
            if (hasAsm)
                fl = x86HideAsm(fl, asmBodies);
            fl = peepholeFallthroughLines(peepholeLeaLines(peepholeCopyPropLines(fl)));
            fl = peepholeLeaLines(peepholeTailDupLines(peepholeFlagsLines(fl)));
            if (hasAsm)
                fl = x86RestoreAsm(fl, asmBodies, emitted);
            module.append(withVzeroupper(x86JoinLines(fl), fn.simdLevel() != (String*)0, _buildFma));
            _out = module;
            }
        // The matrix kernels the module calls (idiom-matmul): `_auto` is
        // dispatched like a vectorised function (a stub, three bodies, a table
        // row); a fixed tier is one body under the called name.
        // A `_fast` name is the fused kernel (C's multiply-adds, :goal(speed)):
        // each sum a vfmadd231 in k order at the AVX2 and AVX-512 tiers; the
        // base tier, which has no FMA, multiplies and then adds, as nothing
        // fuses at that level (#993).
        _kernelBodies = new Array();
        for (u32 e = (u32)0; e < (u32)2; e = e + (u32)1)
            for (u32 t = (u32)0; t < (u32)4; t = t + (u32)1)
                for (u32 fz = (u32)0; fz < (u32)2; fz = fz + (u32)1)
                {
                u8* et = e == (u32)0 ? "f32" : "f64";
                u8* tier = t == (u32)0 ? "auto" : (t == (u32)1 ? "base" : (t == (u32)2 ? "avx2" : "avx512"));
                bool fused = fz == (u32)1;
                String* nm = String.withFormat("__xt_x86_gemm_%s_%s%s", et, tier, fused ? "_fast" : "");
                if (!CgCommon.referencesSymbol(m, nm))
                    continue;
                bool f64 = e == (u32)1;
                if (t != (u32)0)
                    {
                    _out.append(x86GemmKernel(f64, String.withCString(tier), nm, fused));
                    continue;
                    }
                _out.appendFormat("\t.text\n%s:\n\tjmp\tqword ptr [rip + __simd_%s]\n", nm.cString(), nm.cString());
                for (u32 k = (u32)1; k < (u32)4; k = k + (u32)1)
                    {
                    u8* kt = k == (u32)1 ? "base" : (k == (u32)2 ? "avx2" : "avx512");
                    String* body = String.withFormat("%s$%s", nm.cString(), kt);
                    _out.append(x86GemmKernel(f64, String.withCString(kt), body, fused));
                    _kernelBodies.add((Object*)body);
                    }
                _simdNames.add((Object*)nm);
                }
        // The int8 kernels (#154), one per signedness of A and B, dispatched as
        // the float ones are; no fused form (an integer sum is exact).
        for (u32 e = (u32)0; e < (u32)4; e = e + (u32)1)
            for (u32 t = (u32)0; t < (u32)4; t = t + (u32)1)
                {
                bool sa = e < (u32)2;
                bool sb = (e & (u32)1) == (u32)0;
                u8* tier = t == (u32)0 ? "auto" : (t == (u32)1 ? "base" : (t == (u32)2 ? "avx2" : "avx512"));
                String* nm = String.withFormat("__xt_x86_gemm_%s%s_%s", sa ? "s8" : "u8", sb ? "s8" : "u8", tier);
                if (!CgCommon.referencesSymbol(m, nm))
                    continue;
                if (t != (u32)0)
                    {
                    _out.append(x86Gemm8Kernel(sa, sb, String.withCString(tier), nm));
                    continue;
                    }
                _out.appendFormat("\t.text\n%s:\n\tjmp\tqword ptr [rip + __simd_%s]\n", nm.cString(), nm.cString());
                for (u32 k = (u32)1; k < (u32)4; k = k + (u32)1)
                    {
                    u8* kt = k == (u32)1 ? "base" : (k == (u32)2 ? "avx2" : "avx512");
                    String* body = String.withFormat("%s$%s", nm.cString(), kt);
                    _out.append(x86Gemm8Kernel(sa, sb, String.withCString(kt), body));
                    _kernelBodies.add((Object*)body);
                    }
                _simdNames.add((Object*)nm);
                }
        // The bf16 kernels (#154), dispatched as the float ones are.
        for (u32 t = (u32)0; t < (u32)4; t = t + (u32)1)
            for (u32 fz = (u32)0; fz < (u32)2; fz = fz + (u32)1)
                {
                u8* tier = t == (u32)0 ? "auto" : (t == (u32)1 ? "base" : (t == (u32)2 ? "avx2" : "avx512"));
                String* nm = String.withFormat("__xt_x86_gemm_bf16_%s%s", tier, fz == (u32)1 ? "_fast" : "");
                if (!CgCommon.referencesSymbol(m, nm))
                    continue;
                if (t != (u32)0)
                    {
                    _out.append(fz == (u32)1 && t == (u32)3 ? x86GemmBf16FastKernel(nm) : x86GemmBf16Kernel(String.withCString(tier), nm));
                    continue;
                    }
                _out.appendFormat("\t.text\n%s:\n\tjmp\tqword ptr [rip + __simd_%s]\n", nm.cString(), nm.cString());
                for (u32 k = (u32)1; k < (u32)4; k = k + (u32)1)
                    {
                    u8* kt = k == (u32)1 ? "base" : (k == (u32)2 ? "avx2" : "avx512");
                    String* body = String.withFormat("%s$%s", nm.cString(), kt);
                    _out.append(fz == (u32)1 && k == (u32)3 ? x86GemmBf16FastKernel(body) : x86GemmBf16Kernel(String.withCString(kt), body));
                    _kernelBodies.add((Object*)body);
                    }
                _simdNames.add((Object*)nm);
                }
        // The skinny product's kernels (#927), for ParSkinny: a stub, three
        // bodies (the base tier does no outputs: the loops do them all) and a
        // table row as a dispatched function has, but the stub's slot starts
        // at a resolver that fills it on the first call, through the same
        // _xt_simd_select4 (XC_SIMD included), not at load. A module whose
        // only dispatch is these then has no load-time constructor:
        // libRuntime, which carries them, keeps none, as before them, and
        // still loads into a program linked from objects.
        for (u32 t = (u32)0; t < (u32)4; t = t + (u32)1)
            {
            String* nm = String.withFormat("__xt_x86_skinny%s", t == (u32)0 ? "_f32" : (t == (u32)1 ? "_bf16" : (t == (u32)2 ? "_f16" : "c_f32")));
            // System V only (ParGemm names them nowhere else): on win64 a
            // reference stays undefined at the link rather than calling a body
            // that reads rdi.
            if (_win64 || !CgCommon.referencesSymbol(m, nm))
                continue;
            u8* n = nm.cString();
            _out.appendFormat("\t.text\n%s:\n\tjmp\tqword ptr [rip + __xtsk_slot%s]\n", n, n);
            // the first call: rdi (the arguments) kept, the stack aligned
            _out.appendFormat("%s$pick:\n\tpush\trdi\n\tlea\trdi, [rip + __xtsk_table%s]\n\tmov\tesi, 1\n"
                              "\tcall\t_xt_simd_select4\n\tpop\trdi\n\tjmp\tqword ptr [rip + __xtsk_slot%s]\n", n, n, n);
            for (u32 k = (u32)1; k < (u32)4; k = k + (u32)1)
                {
                u8* kt = k == (u32)1 ? "base" : (k == (u32)2 ? "avx2" : "avx512");
                String* body = String.withFormat("%s$%s", n, kt);
                _out.append(x86SkinnyKernel(t, k, body));
                }
            _out.appendFormat("\t.data\n\t.p2align 3\n__xtsk_slot%s:\n\t.quad\t%s$pick\n"
                              "__xtsk_table%s:\n\t.quad\t__xtsk_slot%s, %s$base, %s$avx2, %s$avx512\n\t.text\n",
                              n, n, n, n, n, n, n);
            }
        // The selection: a table of {slot, base, avx2, avx512} and a load-time
        // constructor handing it to _xt_simd_select, first in the list.
        if (_simdNames.count() > (u32)0)
            {
            _out.appendFormat("\t.text\n__xt_simd_init:\n\tlea\t%s, [rip + __xt_simd_table]\n"
                              "\tmov\t%s, %lu\n\tjmp\t_xt_simd_select4\n",
                              _win64 ? "rcx" : "rdi", _win64 ? "edx" : "esi",
                              _simdNames.count());
            _out.appendCString("\t.data\n\t.p2align 3\n");
            for (u32 i = (u32)0; i < _simdNames.count(); i = i + (u32)1)
                {
                String* nm = (String*)_simdNames.get(i);
                _out.appendFormat("__simd_%s:\n\t.quad\t%s$base\n", nm.cString(), nm.cString());
                }
            _out.appendCString("__xt_simd_table:\n");
            // A level whose clone the prune dropped (it gained no wider
            // vectors) takes the next one down: avx512 -> avx2 -> base.
            for (u32 i = (u32)0; i < _simdNames.count(); i = i + (u32)1)
                {
                String* nm = (String*)_simdNames.get(i);
                String* b = String.withString(nm);
                b.appendCString("$base");
                String* a2 = String.withString(nm);
                a2.appendCString("$avx2");
                if (!simdHas(m, a2) && !hasString(_kernelBodies, a2))
                    a2 = b;
                String* a5 = String.withString(nm);
                a5.appendCString("$avx512");
                if (!simdHas(m, a5) && !hasString(_kernelBodies, a5))
                    a5 = a2;
                _out.appendFormat("\t.quad\t__simd_%s, %s, %s, %s\n",
                                  nm.cString(), b.cString(), a2.cString(), a5.cString());
                }
            }
        // The Crypto framework's kernels the module calls (#1794).
        bool cryCaps = CgCommon.referencesSymbol(m, String.withCString("__xc_k_crypto_caps"));
        if (cryCaps)
            _out.append(cryptoCapsKernel());
        if (CgCommon.referencesSymbol(m, String.withCString("__xc_k_aes_ctr")))
            _out.append(cryptoAesCtrKernel());
        if (CgCommon.referencesSymbol(m, String.withCString("__xc_k_ghash")))
            _out.append(cryptoGhashKernel());
        if (cryCaps)
            _out.append(cryptoCapsData());
        emitModuleData(m);
        return _out;
        }

    // ── The Crypto framework's kernels (#1794) ───────────────────────────
    // On the x86-64 rows __xc_crypto_caps(), __xc_aes_ctr(...) and
    // __xc_ghash(...) are calls of these (LowerBase.lowerCryptoBuiltin), and
    // each is emitted once in a module that calls it, under a module-private
    // label, as the matrix kernels are. They are leaves on rax, rcx, rdx,
    // r8-r11 and xmm0-xmm7, volatile under System V and win64 alike but for
    // xmm6 and xmm7, which win64 keeps in the caller's home space while the
    // kernel runs. No branch or address depends on a key or the data, and the
    // vector registers that held either are cleared before they return.

    // caps: bit 0 AES-NI, bit 1 PCLMULQDQ, bit 2 SHA-NI, each only with SSSE3
    // (the kernels' PSHUFB), asked once of cpuid (leaf 1 ECX bits 25, 1 and 9;
    // leaf 7 EBX bit 29 where the CPU has leaf 7) and kept in
    // __xc_crypto_state (0 not asked yet, else 0x80 | the bits). rbx, which
    // cpuid writes, waits in r8.
    String* cryptoCapsKernel(void)
        {
        String* o = new String();
        o.appendCString("\t.text\n\t.p2align 4\n__xc_k_crypto_caps:\n"
                        "\tmovzx\teax, byte ptr [rip + __xc_crypto_state]\n\ttest\teax, eax\n\tjz\t.Lxccaps_ask\n"
                        "\tand\teax, 7\n\tret\n.Lxccaps_ask:\n"
                        "\tmov\tr8, rbx\n\txor\teax, eax\n\txor\tecx, ecx\n\tcpuid\n\tmov\tr9d, eax\n"
                        "\tmov\teax, 1\n\txor\tecx, ecx\n\tcpuid\n"
                        "\tmov\tr10d, ecx\n\tshr\tr10d, 25\n\tand\tr10d, 1\n\tmov\tr11d, ecx\n\tand\tr11d, 2\n\tor\tr10d, r11d\n"
                        "\tshr\tecx, 9\n\tand\tecx, 1\n\tneg\tecx\n\tmov\tr11d, ecx\n"
                        "\txor\tebx, ebx\n\tcmp\tr9d, 7\n\tjb\t.Lxccaps_sha\n\tmov\teax, 7\n\txor\tecx, ecx\n\tcpuid\n"
                        ".Lxccaps_sha:\n\tshr\tebx, 27\n\tand\tebx, 4\n\tor\tr10d, ebx\n\tand\tr10d, r11d\n\tor\tr10d, 128\n"
                        "\tmov\teax, r10d\n\tmov\tbyte ptr [rip + __xc_crypto_state], al\n\tand\teax, 7\n"
                        "\tmov\trbx, r8\n\tret\n");
        return o;
        }

    // The caps kernel's state byte.
    String* cryptoCapsData(void)
        {
        return String.withCString("\t.data\n__xc_crypto_state:\n\t.byte\t0\n\t.text\n");
        }

    // A 16-byte PSHUFB mask into xmm<x>, its two halves through r10 and
    // xmm<t>.
    String* cryptoMask(u32 x, u32 t, u8* lo, u8* hi)
        {
        return String.withFormat("\tmovabs\tr10, %s\n\tmovq\txmm%u, r10\n\tmovabs\tr10, %s\n\tmovq\txmm%u, r10\n"
                                 "\tpunpcklqdq\txmm%u, xmm%u\n", lo, x, hi, t, x, t);
        }

    // win64 keeps xmm6 and xmm7 in the caller's home space while a kernel
    // runs; System V has no callee-saved vector register.
    String* cryptoSaveXmm(void)
        {
        if (!_win64)
            return new String();
        return String.withCString("\tmovdqu\txmmword ptr [rsp+8], xmm6\n\tmovdqu\txmmword ptr [rsp+24], xmm7\n");
        }

    // Clear xmm0-xmm5, then restore (win64) or clear xmm6 and xmm7.
    String* cryptoClearXmm(void)
        {
        String* o = new String();
        for (u32 r = (u32)0; r < (u32)6; r = r + (u32)1)
            o.appendFormat("\tpxor\txmm%u, xmm%u\n", r, r);
        if (_win64)
            o.appendCString("\tmovdqu\txmm6, xmmword ptr [rsp+8]\n\tmovdqu\txmm7, xmmword ptr [rsp+24]\n");
        else
            o.appendCString("\tpxor\txmm6, xmm6\n\tpxor\txmm7, xmm7\n");
        return o;
        }

    // Encrypt blocks xmm0..xmm(nb-1) under the FIPS 197 schedule at rk, r10
    // pointing at its last round key: key 0 by PXOR, then AESENC with each
    // middle key, 13 from r10-208 at 14 rounds, 11 from r10-176 at 12, 9
    // from r10-144 at 10 (rn the rounds; public, so a branch on it is fine),
    // and AESENCLAST with the last. Each key passes through xmm4.
    String* cryptoAesBlocks(u32 nb, u8* L, u8* rk, u8* rn)
        {
        String* o = String.withFormat("\tmovdqu\txmm4, xmmword ptr [%s]\n", rk);
        for (u32 b = (u32)0; b < nb; b = b + (u32)1)
            o.appendFormat("\tpxor\txmm%u, xmm4\n", b);
        o.appendFormat("\tcmp\t%s, 12\n\tjb\t.Lxcaes_%s10\n\tje\t.Lxcaes_%s12\n", rn, L, L);
        for (u32 k = (u32)13; k >= (u32)1; k = k - (u32)1)
            {
            if (k == (u32)11)
                o.appendFormat(".Lxcaes_%s12:\n", L);
            if (k == (u32)9)
                o.appendFormat(".Lxcaes_%s10:\n", L);
            o.appendFormat("\tmovdqu\txmm4, xmmword ptr [r10-%u]\n", k * (u32)16);
            for (u32 b = (u32)0; b < nb; b = b + (u32)1)
                o.appendFormat("\taesenc\txmm%u, xmm4\n", b);
            }
        o.appendCString("\tmovdqu\txmm4, xmmword ptr [r10]\n");
        for (u32 b = (u32)0; b < nb; b = b + (u32)1)
            o.appendFormat("\taesenclast\txmm%u, xmm4\n", b);
        return o;
        }

    // aes_ctr(roundKeys, rounds, counter, src, dst, blocks): System V's rdi,
    // esi, rdx, rcx, r8, r9d; win64's rcx, edx, r8, r9, then the stack above
    // the home space, read into r11 and eax. The counter lives in xmm6 with
    // each 32-bit lane in host order (PSHUFB by the mask in xmm7), so the
    // last lane steps by PADDD of xmm5 = {0, 0, 0, 1}, mod 2^32, and the same
    // PSHUFB gives each block. Four blocks at a time in xmm0-xmm3, then one;
    // every block's source is read before its output is written, so src ==
    // dst is fine. The next counter is stored back.
    String* cryptoAesCtrKernel(void)
        {
        u8* rk = _win64 ? "rcx" : "rdi";
        u8* rn = _win64 ? "edx" : "esi";
        u8* cp = _win64 ? "r8" : "rdx";
        u8* sr = _win64 ? "r9" : "rcx";
        u8* ds = _win64 ? "r11" : "r8";
        u8* nb = _win64 ? "eax" : "r9d";
        String* o = String.withCString("\t.text\n\t.p2align 4\n__xc_k_aes_ctr:\n");
        if (_win64)
            o.appendCString("\tmov\tr11, qword ptr [rsp+40]\n\tmov\teax, dword ptr [rsp+48]\n");
        o.appendFormat("\ttest\t%s, %s\n\tjz\t.Lxcaes_ret\n", nb, nb);
        o.append(cryptoSaveXmm());
        o.append(cryptoMask((u32)7, (u32)5, "0x0405060700010203", "0x0C0D0E0F08090A0B"));
        o.appendFormat("\tmov\tr10d, 1\n\tmovq\txmm5, r10\n\tpshufd\txmm5, xmm5, 21\n"
                       "\tmovdqu\txmm6, xmmword ptr [%s]\n\tpshufb\txmm6, xmm7\n"
                       "\tmov\tr10d, %s\n\tshl\tr10, 4\n\tadd\tr10, %s\n"
                       "\tcmp\t%s, 4\n\tjb\t.Lxcaes_tail\n.Lxcaes_four:\n", cp, rn, rk, nb);
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            o.appendFormat("\tmovdqa\txmm%u, xmm6\n\tpshufb\txmm%u, xmm7\n\tpaddd\txmm6, xmm5\n", b, b);
        o.append(cryptoAesBlocks((u32)4, "f", rk, rn));
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            {
            if (b == (u32)0)
                o.appendFormat("\tmovdqu\txmm4, xmmword ptr [%s]\n", sr);
            else
                o.appendFormat("\tmovdqu\txmm4, xmmword ptr [%s+%u]\n", sr, b * (u32)16);
            o.appendFormat("\tpxor\txmm%u, xmm4\n", b);
            }
        for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
            {
            if (b == (u32)0)
                o.appendFormat("\tmovdqu\txmmword ptr [%s], xmm0\n", ds);
            else
                o.appendFormat("\tmovdqu\txmmword ptr [%s+%u], xmm%u\n", ds, b * (u32)16, b);
            }
        o.appendFormat("\tadd\t%s, 64\n\tadd\t%s, 64\n\tsub\t%s, 4\n\tcmp\t%s, 4\n\tjae\t.Lxcaes_four\n"
                       ".Lxcaes_tail:\n\ttest\t%s, %s\n\tjz\t.Lxcaes_end\n.Lxcaes_one:\n"
                       "\tmovdqa\txmm0, xmm6\n\tpshufb\txmm0, xmm7\n\tpaddd\txmm6, xmm5\n", sr, ds, nb, nb, nb, nb);
        o.append(cryptoAesBlocks((u32)1, "o", rk, rn));
        o.appendFormat("\tmovdqu\txmm4, xmmword ptr [%s]\n\tpxor\txmm0, xmm4\n\tmovdqu\txmmword ptr [%s], xmm0\n"
                       "\tadd\t%s, 16\n\tadd\t%s, 16\n\tsub\t%s, 1\n\tjnz\t.Lxcaes_one\n"
                       ".Lxcaes_end:\n\tpshufb\txmm6, xmm7\n\tmovdqu\txmmword ptr [%s], xmm6\n", sr, ds, sr, ds, nb, cp);
        o.append(cryptoClearXmm());
        o.appendCString(".Lxcaes_ret:\n\tret\n");
        return o;
        }

    // ghash(hTable, y, data, blocks): System V's rdi, rsi, rdx, ecx; win64's
    // rcx, rdx, r8, r9d. y = (y ^ block) * H for each block. PSHUFB by the
    // byte-reversing mask in xmm2 makes each 16 bytes one 128-bit value whose
    // top bit is GCM's x^0, where four PCLMULQDQ give the 256-bit product
    // xmm4:xmm3 shifted right by one bit. The product moves left a bit and
    // reduces modulo x^128 + x^7 + x^2 + x + 1 by shifts in the same bit
    // order (the carry-less multiplication white paper's gfmul). Y stays
    // byte-reversed in xmm0 and H in xmm1 between blocks.
    String* cryptoGhashKernel(void)
        {
        u8* hp = _win64 ? "rcx" : "rdi";
        u8* yp = _win64 ? "rdx" : "rsi";
        u8* dp = _win64 ? "r8" : "rdx";
        u8* nb = _win64 ? "r9d" : "ecx";
        String* o = String.withFormat("\t.text\n\t.p2align 4\n__xc_k_ghash:\n\ttest\t%s, %s\n\tjz\t.Lxcgh_ret\n", nb, nb);
        o.append(cryptoSaveXmm());
        o.append(cryptoMask((u32)2, (u32)3, "0x08090A0B0C0D0E0F", "0x0001020304050607"));
        o.appendFormat("\tmovdqu\txmm1, xmmword ptr [%s]\n\tpshufb\txmm1, xmm2\n"
                       "\tmovdqu\txmm0, xmmword ptr [%s]\n\tpshufb\txmm0, xmm2\n"
                       ".Lxcgh_loop:\n\tmovdqu\txmm3, xmmword ptr [%s]\n\tpshufb\txmm3, xmm2\n\tpxor\txmm0, xmm3\n", hp, yp, dp);
        o.appendCString("\tmovdqa\txmm3, xmm0\n\tpclmulqdq\txmm3, xmm1, 0\n"
                        "\tmovdqa\txmm4, xmm0\n\tpclmulqdq\txmm4, xmm1, 17\n"
                        "\tmovdqa\txmm5, xmm0\n\tpclmulqdq\txmm5, xmm1, 16\n"
                        "\tpclmulqdq\txmm0, xmm1, 1\n\tpxor\txmm5, xmm0\n"
                        "\tmovdqa\txmm0, xmm5\n\tpslldq\txmm0, 8\n\tpsrldq\txmm5, 8\n\tpxor\txmm3, xmm0\n\tpxor\txmm4, xmm5\n");
        o.appendCString("\tmovdqa\txmm5, xmm3\n\tpsrld\txmm5, 31\n\tmovdqa\txmm6, xmm4\n\tpsrld\txmm6, 31\n"
                        "\tpslld\txmm3, 1\n\tpslld\txmm4, 1\n\tmovdqa\txmm7, xmm5\n\tpsrldq\txmm7, 12\n"
                        "\tpslldq\txmm6, 4\n\tpslldq\txmm5, 4\n\tpor\txmm3, xmm5\n\tpor\txmm4, xmm6\n\tpor\txmm4, xmm7\n");
        o.appendCString("\tmovdqa\txmm5, xmm3\n\tpslld\txmm5, 31\n\tmovdqa\txmm6, xmm3\n\tpslld\txmm6, 30\n"
                        "\tmovdqa\txmm7, xmm3\n\tpslld\txmm7, 25\n\tpxor\txmm5, xmm6\n\tpxor\txmm5, xmm7\n"
                        "\tmovdqa\txmm6, xmm5\n\tpsrldq\txmm6, 4\n\tpslldq\txmm5, 12\n\tpxor\txmm3, xmm5\n"
                        "\tmovdqa\txmm0, xmm3\n\tpsrld\txmm0, 1\n\tmovdqa\txmm5, xmm3\n\tpsrld\txmm5, 2\n"
                        "\tmovdqa\txmm7, xmm3\n\tpsrld\txmm7, 7\n\tpxor\txmm0, xmm5\n\tpxor\txmm0, xmm7\n\tpxor\txmm0, xmm6\n"
                        "\tpxor\txmm3, xmm0\n\tpxor\txmm4, xmm3\n\tmovdqa\txmm0, xmm4\n");
        o.appendFormat("\tadd\t%s, 16\n\tsub\t%s, 1\n\tjnz\t.Lxcgh_loop\n"
                       "\tpshufb\txmm0, xmm2\n\tmovdqu\txmmword ptr [%s], xmm0\n", dp, nb, yp);
        o.append(cryptoClearXmm());
        o.appendCString(".Lxcgh_ret:\n\tret\n");
        return o;
        }

    // ── Frame ────────────────────────────────────────────────────────────
    //
    // One slot per non-memory value at [rbp-off], laid out in VALUE-ID order —
    // an aggregate gets its whole extent, so AddrOf of a pinned local addresses
    // real storage. The callee-save area follows, then (Win64) the hidden sret
    // pointer, and the whole thing rounds to 16 so rsp stays aligned at a call.
    Map* _slot;
    u32 _frame;
    bool _canary;      // this frame keeps a stack canary at [rbp-8]
    u32 _scrubN;       // the next frame scrub's loop label number (#1605)
    u32 _canaryN;      // the module's canary-check labels, numbered from 1
    u32 _fiN;          // the module's float-to-int fix-up labels, numbered from 1
    Homing* _homing;
    bool _seh;         // win64 unwind tables for this function (C/C++ input)
    u32 _sehResv;      // its largest call area, folded into the frame (_seh)
    Array* _homeSaves; // callee-saved registers used, in pool order
    Map* _homeSaveOff; // register -> its [rbp-off]
    u32 _sretOff;      // Win64's hidden result pointer, or 0
    bool _hasAsm;      // an inline-asm body: home nothing
    bool _needMulHiIdx; // emitVMulHi's AVX-512 merge used its lane-order constant

    void emitFunction(IRFunc* fn)
        {
        _fn = fn;
        _hasAsm = functionHasAsm(fn);
        // win64 unwind tables (C/C++ input): rsp fixed after the prologue, so
        // a call site's frame is the prologue's (a function whose rsp moved
        // at run time could not be described so; xcc has none: every alloca
        // is a fixed slot). Inline asm may move rsp: no table there.
        _seh = gX86EhTables && _win64 && !_hasAsm;
        _sehResv = (u32)0;
        // The function's own text, rewritten by finishSeh, then added.
        String* sehOuter = (String*)0;
        if (_seh)
            {
            sehOuter = _out;
            _out = new String();
            }
        pairSelects(fn);
        assignSlots(fn);
        buildDefOf(fn);
        computeVecLoadFolds(fn);
        assignVectorRegs(fn);
        computeFoldsAndFusion(fn); // both feed the allocator's exclusion set
        assignHomes(fn);
        homeHighConstants(fn);
        // The callee-save area sits past the value slots, then Win64's hidden
        // result pointer; the frame rounds to 16 so rsp stays aligned at a call.
        u32 cur = _frame;
        // An asm block's `: clobbers(...)` (#834): the callee-saved registers
        // it names join the save area in pool order (rbx, r12..r15, then
        // Windows' rdi and rsi), and its xmm6..xmm15 the xmm saves below, so
        // the prologue saves them and every epilogue restores them. As the
        // reference.
        i64 clob = asmClobberMask(fn);
        if (clob != (i64)0)
            {
            if ((clob & (((i64)1 << (i64)18) - (i64)1)) != (i64)0)
                unsupported(String.withCString("inline asm clobbers(...) names an arm64 register"));
            if (!_win64 && (clob >> (i64)23) != (i64)0)
                unsupported(String.withCString("inline asm clobbers(...) names rdi, rsi or xmm6-xmm15, which System V does not preserve"));
            Array* names = new Array();
            names.add((Object*)String.withCString("rbx"));
            names.add((Object*)String.withCString("r12"));
            names.add((Object*)String.withCString("r13"));
            names.add((Object*)String.withCString("r14"));
            names.add((Object*)String.withCString("r15"));
            names.add((Object*)String.withCString("rdi"));
            names.add((Object*)String.withCString("rsi"));
            Array* sorted = new Array();
            for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
                {
                String* r = (String*)names.get(i);
                bool had = false;
                for (u32 k = (u32)0; k < _homeSaves.count(); k = k + (u32)1)
                    if (((String*)_homeSaves.get(k)).equals(r))
                        had = true;
                if (had || ((clob >> (i64)((u32)18 + i)) & (i64)1) != (i64)0)
                    sorted.add((Object*)r);
                }
            _homeSaves = sorted;
            }
        _homeSaveOff = new Map();
        for (u32 i = (u32)0; i < _homeSaves.count(); i = i + (u32)1)
            {
            cur = cur + (u32)8;
            _homeSaveOff.set((Hashable*)(String*)_homeSaves.get(i), (Object*)Number.withU32(cur));
            }
        // Win64 makes xmm6-xmm15 callee-saved (their low 128 bits), and every
        // float home and vector register here may be one of them: a Windows
        // caller of this function (a CRT callback, a window procedure, MSVC
        // code) kept its own values there. Each one used is saved below the
        // integer saves and restored with them. Nothing else in a function
        // body names xmm6 and up.
        _xmmSaves = new Array();
        _xmmSaveOff = new Map();
        if (_win64)
            {
            for (u32 r = (u32)6; r <= (u32)15; r = r + (u32)1)
                if (usesVecRegNumber(r) || ((clob >> (i64)((u32)19 + r)) & (i64)1) != (i64)0)
                    {
                    String* x = String.withFormat("xmm%lu", r);
                    cur = cur + (u32)16;
                    _xmmSaves.add((Object*)x);
                    _xmmSaveOff.set((Hashable*)x, (Object*)Number.withU32(cur));
                    }
            }
        _sretOff = (u32)0;
        bool hasSret = returnsBigAgg(fn.ret()) || returnsSysVMemAgg(fn.ret());
        if (hasSret)
            {
            cur = cur + (u32)8;
            _sretOff = cur;
            }
        _frame = (cur + (u32)15) & ~(u32)15;

        // A function named after a register (`si`, `ax`, `r8`) is renamed as a
        // data symbol is: the assembler reads `call si` as an indirect call
        // through the register, and the program jumps into whatever it held.
        String* fname = safeSym(fn.name());
        // Every function starts on 16 bytes, as clang's and GCC's (method_call,
        // 2026-11-02). As the original.
        _out.appendCString("\t.p2align\t4, 0x90\n");
        // `.type … @function` is ELF-only; PE/COFF rejects it.
        if (_win64)
            _out.appendFormat("\t.globl\t%s\n%s:\n", fname.cString(), fname.cString());
        else
            _out.appendFormat("\t.globl\t%s\n\t.type\t%s, @function\n%s:\n",
                              fname.cString(), fname.cString(), fname.cString());
        if (_seh)
            _out.appendFormat("\t.seh_proc\t%s\n", fname.cString());
        // -g: the prologue belongs to the function's first line, not to
        // whatever line the previous function ended on.
        Array* dbgFiles = IRDbg.files();
        for (u32 fi = (u32)0; fi < dbgFiles.count(); fi = fi + (u32)1)
            _out.appendFormat("\t.file\t%lu \"%s\"\n", fi + (u32)1, ((String*)dbgFiles.get(fi)).cString());
        bool haveLoc = fn.hasDbg();
        u32 lf = fn.dbgFile();
        u32 ll = fn.dbgLine();
        u32 lc = fn.dbgCol();
        if (!haveLoc)
            {
            for (u32 b = (u32)0; b < fn.blocks().count() && !haveLoc; b = b + (u32)1)
                {
                IRBlock* blk = (IRBlock*)fn.blocks().get(b);
                for (u32 k = (u32)0; k < blk.insns().count(); k = k + (u32)1)
                    {
                    IRInsn* di = (IRInsn*)blk.insns().get(k);
                    if (di.hasDbg())
                        {
                        haveLoc = true;
                        lf = di.dbgFile();
                        ll = di.dbgLine();
                        lc = di.dbgCol();
                        break;
                        }
                    }
                }
            }
        if (haveLoc)
            _out.appendFormat("\t.loc\t%lu %lu %lu\n", lf + (u32)1, ll, lc);
        // -g: each variable's slot (rbp - offset, rbp being DWARF register 6),
        // for the debug information.
        for (u32 pi = (u32)0; pi < fn.pinned().count(); pi = pi + (u32)1)
            {
            IRPinned* pl = (IRPinned*)fn.pinned().get(pi);
            if (pl.srcName() == (String*)0 || !hasSlot(pl.val()))
                continue;
            _out.appendFormat("\t%s\t\"%s\" 6 -%lu \"%s\"\n",
                              pl.isParam() ? ".xc_param" : ".xc_var", pl.srcName().cString(),
                              slotOf(pl.val()), pl.ty().cString());
            }
        _lastDbg = false;
        _out.appendCString(_seh ? "\tpush\trbp\n\t.seh_pushreg\trbp\n\tmov\trbp, rsp\n" : "\tpush\trbp\n\tmov\trbp, rsp\n");
        // Windows commits a thread's stack one guard page at a time, so a
        // frame over a page must touch each page in order: one `sub rsp, N`
        // lands past the guard page and faults (bug 599: 0xC0000005 on real
        // Windows; Wine commits the whole stack, so it never showed there).
        // Unrolled, so it needs no labels; r11 is volatile and holds no
        // argument here.
        u32 rest = _frame;
        if (_win64 && !_seh)
            while (rest > (u32)4096)
                {
                _out.appendCString("\tsub\trsp, 4096\n\tmov\tr11, [rsp]\n");
                rest = rest - (u32)4096;
                }
        // _seh: the whole frame, call area included, known at the end
        // (finishSeh writes the probes and the sub there).
        if (_seh)
            _out.appendCString("\t@@XC_SEH_ALLOC@@\n");
        else if (rest != (u32)0)
            _out.appendFormat("\tsub\trsp, %lu\n", rest);
        // r11 is volatile and carries no argument on either ABI.
        if (_canary)
            _out.appendCString("\tmov\tr11, qword ptr [rip + __xt_stack_guard]\n\tmov\tqword ptr [rbp-8], r11\n");
        for (u32 i = (u32)0; i < _homeSaves.count(); i = i + (u32)1)
            {
            String* r = (String*)_homeSaves.get(i);
            _out.appendFormat("\tmov\t[rbp-%lu], %s\n",
                              ((Number*)_homeSaveOff.get((Hashable*)r)).asU32(), r.cString());
            if (_seh)
                _out.appendFormat("\t@@XC_SEH_SAVE %s@@\n", r.cString());
            }
        // The call frame is rbp + 16: rbp at its bottom, the return address
        // above it, each saved register at rbp - off. DWARF numbers: rbx 3,
        // rsi 4, rdi 5, rbp 6, r8-r15 8-15, the return address 16.
        if (gX86EhTables && !_win64)
            {
            String* sv = String.withCString("\t.xc_saves 6:-16 16:-8");
            for (u32 i = (u32)0; i < _homeSaves.count(); i = i + (u32)1)
                {
                String* r = (String*)_homeSaves.get(i);
                i64 dw = (i64)-1;
                if (r.equals(String.withCString("rbx"))) dw = (i64)3;
                else if (r.equals(String.withCString("rsi"))) dw = (i64)4;
                else if (r.equals(String.withCString("rdi"))) dw = (i64)5;
                else if (r.byteLength() >= (u32)2 && r.byteAt((u32)0) == (u8)'r' && r.byteAt((u32)1) >= (u8)'0' && r.byteAt((u32)1) <= (u8)'9')
                    {
                    dw = (i64)0;
                    for (u32 k = (u32)1; k < r.byteLength(); k = k + (u32)1)
                        dw = dw * (i64)10 + (i64)(r.byteAt(k) - (u8)'0');
                    }
                if (dw < (i64)0) continue;
                sv.appendFormat(" %ld:%ld", dw,
                                (i64)0 - (i64)16 - (i64)((Number*)_homeSaveOff.get((Hashable*)r)).asU32());
                }
            sv.appendCString("\n");
            _out.append(sv);
            }
        for (u32 i = (u32)0; i < _xmmSaves.count(); i = i + (u32)1)
            {
            String* x = (String*)_xmmSaves.get(i);
            _out.appendFormat("\tmovups\t[rbp-%lu], %s\n",
                              ((Number*)_xmmSaveOff.get((Hashable*)x)).asU32(), x.cString());
            if (_seh)
                _out.appendFormat("\t@@XC_SEH_SAVE %s@@\n", x.cString());
            }
        if (_seh)
            _out.appendCString("\t.seh_endprologue\n");
        if (hasSret)
            _out.appendFormat("\tmov\t[rbp-%lu], %s\n", _sretOff,
                              _win64 ? "rcx" : "rdi");
        if (_win64)
            spillWin64Params(fn, hasSret);
        else
            spillSysVParams(fn, hasSret);
        seedHomedParams(fn);
        // A loop head is a block some LATER block branches back to. Computed
        // once here, as the original does, so both compilers mark the same set.
        Array* loopHead = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            loopHead.add((Object*)Number.with((u32)0));
        for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1)
            {
            IRBlock* pb = (IRBlock*)fn.blocks().get(bi);
            if (pb.term() == (IRInsn*)0)
                continue;
            for (u32 q = (u32)0; q < pb.term().ops().count(); q = q + (u32)1)
                {
                IROperand* o = (IROperand*)pb.term().ops().get(q);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0)
                    continue;
                for (u32 hb = (u32)0; hb < fn.blocks().count(); hb = hb + (u32)1)
                    if ((IRBlock*)fn.blocks().get(hb) == o.blk() && hb <= bi)
                        loopHead.set(hb, (Object*)Number.with((u32)1));
                }
            }
        _edgeStubs = new String();
        ehPrepare(fn);
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            emitBlock(fn, (IRBlock*)fn.blocks().get(b),
                      ((Number*)loopHead.get(b)).asU32() != (u32)0);
        _out.append(_edgeStubs);
        _edgeStubs = (String*)0;
        ehFinish(fn);
        if (_seh)
            {
            finishSeh();
            sehOuter.append(_out);
            _out = sehOuter;
            }
        }

    // win64 unwind tables: the frame is now known, the call area folded in
    // (rspReserve). The prologue's allocation, page by page as Windows
    // commits its stack and all of it inside the prologue, each save's
    // offset from the fixed rsp, and the epilogue's add (left the plain
    // add / pop rbp / ret the unwinder recognises).
    void finishSeh(void)
        {
        u32 total = (_frame + _sehResv + (u32)15) & ~(u32)15;
        String* body = _out;
        String* alloc = new String();
        u32 rest = total;
        while (rest > (u32)4096)
            {
            alloc.appendCString("\tsub\trsp, 4096\n\tmov\tr11, [rsp]\n");
            rest = rest - (u32)4096;
            }
        if (rest != (u32)0)
            alloc.appendFormat("\tsub\trsp, %lu\n", rest);
        if (total != (u32)0)
            alloc.appendFormat("\t.seh_stackalloc\t%lu\n", total);
        body = body.replacing(String.withCString("\t@@XC_SEH_ALLOC@@\n"), alloc);
        body = body.replacing(String.withCString("@@XC_SEH_TOTAL@@"), String.withFormat("%lu", total));
        for (u32 i = (u32)0; i < _homeSaves.count(); i = i + (u32)1)
            {
            String* r = (String*)_homeSaves.get(i);
            u32 off = ((Number*)_homeSaveOff.get((Hashable*)r)).asU32();
            body = body.replacing(String.withFormat("\t@@XC_SEH_SAVE %s@@\n", r.cString()),
                                  String.withFormat("\t.seh_savereg\t%s, %lu\n", r.cString(), total - off));
            }
        for (u32 i = (u32)0; i < _xmmSaves.count(); i = i + (u32)1)
            {
            String* x = (String*)_xmmSaves.get(i);
            u32 off = ((Number*)_xmmSaveOff.get((Hashable*)x)).asU32();
            body = body.replacing(String.withFormat("\t@@XC_SEH_SAVE %s@@\n", x.cString()),
                                  String.withFormat("\t.seh_savexmm\t%s, %lu\n", x.cString(), total - off));
            }
        body.appendCString("\t.seh_endproc\n");
        _out = body;
        }

    // The registers fn's asm blocks name in `: clobbers(...)`, as the parser's
    // target-neutral mask (Node.asmClobberBit): an Asm's operand 1, I64 when
    // a list was given, I16 -1 when not (#834).
    static i64 asmClobberMask(IRFunc* fn)
        {
        i64 m = (i64)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opAsm) || n.ops().count() < (u32)2)
                    continue;
                IROperand* o = (IROperand*)n.ops().get((u32)1);
                if (o.kind() == (u8)OPK_IMMI && o.imm() >= (i64)0)
                    m = m | o.imm();
                }
            }
        return m;
        }

    // rbx and r12-r15 are the callee-saved pool; there is no caller-saved tier
    // here, and floats stay in slots. A function containing inline asm homes
    // nothing: the asm may name a local by its slot.
    void assignHomes(IRFunc* fn)
        {
        _homing = (Homing*)0;
        _homeSaves = new Array();
        if (_hasAsm)
            return;
        Array* callee = new Array();
        callee.add((Object*)String.withCString("rbx"));
        callee.add((Object*)String.withCString("r12"));
        callee.add((Object*)String.withCString("r13"));
        callee.add((Object*)String.withCString("r14"));
        callee.add((Object*)String.withCString("r15"));
        Homing* h = new Homing();
        // A folded address is never materialised and a fused ICmp result is
        // never stored, so a home for either reserves a register for nothing.
        Array* ef = _fold.allKeys();
        for (u32 i = (u32)0; i < ef.count(); i = i + (u32)1)
            h.exclude(((IRValue*)ef.get(i)).pid());
        Array* ec = _fusedCmp.allKeys();
        for (u32 i = (u32)0; i < ec.count(); i = i + (u32)1)
            h.exclude(((IRValue*)ec.get(i)).pid());
        // A ZExt read only as a folded index is never emitted (_zxIdx).
        Array* ez = _zxIdx.allKeys();
        for (u32 i = (u32)0; i < ez.count(); i = i + (u32)1)
            h.exclude(((IRValue*)ez.get(i)).pid());
        Array* es = _selSkip.allKeys();
        for (u32 i = (u32)0; i < es.count(); i = i + (u32)1)
            h.exclude(((IRValue*)es.get(i)).pid());
        // The folds also EXTEND live ranges: a folded address's base and index
        // are read at the Load, not at the elided address op.
        Map* byId = new Map();
        Array* fk = _fold.allKeys();
        for (u32 i = (u32)0; i < fk.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)fk.get(i);
            byId.set((Hashable*)Number.with(v.pid()), _fold.get((Hashable*)v));
            }
        // …and through an unemitted ZExt index, its source is read there.
        for (u32 i = (u32)0; i < ez.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)ez.get(i);
            byId.set((Hashable*)Number.with(v.pid()), _zxIdx.get((Hashable*)v));
            }
        h.setFoldInfo(byId);
        // …and so does a Select-fused ICmp: its compare is re-issued at the
        // Select, so its operands are read there.
        Map* selById = new Map();
        Array* sk = _selSkip.allKeys();
        for (u32 i = (u32)0; i < sk.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)sk.get(i);
            selById.set((Hashable*)Number.with(v.pid()), _selSkip.get((Hashable*)v));
            }
        h.setSelInfo(selById);
        // Floats used to stay in slots entirely, and float_math showed it:
        // sixteen instructions for four of arithmetic, every intermediate
        // stored and immediately reloaded. Every xmm is caller-saved under
        // SysV, so these are a CALLER tier and the allocator's crossesCall
        // test keeps anything live across a call out of them by itself.
        //
        // xmm0/xmm1 are emission scratch and xmm2-xmm15 are the vectoriser's
        // pool. Its registers are given out before this (assignVectorRegs), so
        // in a function with vector values the floats take the ones it left:
        // a `perm[i] = i` loop that vectorised used to put every float in
        // main in a slot (15 slot accesses became 145).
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
            fpCaller.add((Object*)String.withCString("xmm8"));
            fpCaller.add((Object*)String.withCString("xmm9"));
            fpCaller.add((Object*)String.withCString("xmm10"));
            fpCaller.add((Object*)String.withCString("xmm11"));
            fpCaller.add((Object*)String.withCString("xmm12"));
            fpCaller.add((Object*)String.withCString("xmm13"));
            fpCaller.add((Object*)String.withCString("xmm14"));
            fpCaller.add((Object*)String.withCString("xmm15"));
            // xmm2-xmm7 too: in a function with no vector value nothing else
            // uses them, and a value crossing a call (whose arguments go in
            // xmm0-xmm7) is already kept out of this tier. Eight homes left
            // C perlin's five loop-carried floats in slots, written through
            // movd/mov every octave. Win64 makes xmm6/xmm7 callee-saved.
            fpCaller.add((Object*)String.withCString("xmm2"));
            fpCaller.add((Object*)String.withCString("xmm3"));
            fpCaller.add((Object*)String.withCString("xmm4"));
            fpCaller.add((Object*)String.withCString("xmm5"));
            if (!_win64)
                {
                fpCaller.add((Object*)String.withCString("xmm6"));
                fpCaller.add((Object*)String.withCString("xmm7"));
                }
            }
        if (fnHasVector)
            {
            Array* left = new Array();
            for (u32 i = (u32)0; i < fpCaller.count(); i = i + (u32)1)
                {
                String* x = (String*)fpCaller.get(i);
                bool taken = false;
                for (u32 r = (u32)2; r <= (u32)15; r = r + (u32)1)
                    if (x.equals(String.withFormat("xmm%lu", r)) && vecTakesXmm(r))
                        taken = true;
                if (!taken)
                    left.add((Object*)x);
                }
            fpCaller = left;
            }
        // GP caller tier. SysV leaves only five callee-saved registers, so a
        // function with more than five hot values put the rest in slots and the
        // hot loop became store/reload traffic — call_depth spent 25 of its 60
        // loop instructions moving temporaries in and out of the frame. These
        // are caller-saved on their ABI and are NOT emission scratch (rax, rcx
        // and rdx are), so a value that crosses no call may live in one for
        // free. The allocator's crossesCall test is inclusive at both ends, so a
        // value that is an operand OR the result of a call is already barred.
        //
        // A parameter homed in one of these is safe even though four of them are
        // incoming-argument registers: the prologue SPILLS every parameter to
        // its slot first and only then seeds the homes from those slots, so
        // nothing reads an argument register after the seeding starts.
        //
        // Under Win64 rdi and rsi are callee-saved, so only r8-r11 qualify.
        Array* gpCaller = new Array();
        if (!_win64)
            {
            gpCaller.add((Object*)String.withCString("rdi"));
            gpCaller.add((Object*)String.withCString("rsi"));
            }
        gpCaller.add((Object*)String.withCString("r8"));
        gpCaller.add((Object*)String.withCString("r9"));
        gpCaller.add((Object*)String.withCString("r10"));
        gpCaller.add((Object*)String.withCString("r11"));
        h.run(fn, callee, gpCaller, new Array(), fpCaller);
        _homing = h;
        _homeSaves = h.usedCalleeSaved();
        }

    // System V: integer and pointer arguments in rdi, rsi, rdx, rcx, r8, r9;
    // The name of the symbol that carries a function's C marks (byval): its
    // own, or for a CPU-specific copy (`f$avx2`, `f$avx512`) and a dispatched
    // body (`f$base`) the original's, which has no symbol of its own.
    String* ownSymName(IRFunc* fn)
        {
        String* n = fn.name();
        if (symNamed(n) != (IRSymbol*)0)
            return n;
        if (fn.simdBaseName() != (String*)0)
            return fn.simdBaseName();
        String* sfx = String.withCString("$base");
        if (n.hasSuffix(sfx))
            return n.substringBytes((u32)0, n.byteLength() - sfx.byteLength());
        return n;
        }

    // floats in xmm0-7 on an INDEPENDENT counter; anything past those on the
    // stack above the return address.
    void spillSysVParams(IRFunc* fn, bool hasSret)
        {
        Array* iregs = sysvArgRegs();
        // A hidden sret consumes rdi, shifting the GP arguments right by one.
        u32 ireg = hasSret ? (u32)1 : (u32)0;
        // The C byval parameters (the function's own symbol's marks): on the
        // stack whole, at an offset of their alignment, as the caller put them.
        Array* byv = X86_64.byvalMarks(symNamed(ownSymName(fn)), fn.params().count());
        u32 freg = (u32)0;
        u32 sidx = (u32)0;
        for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
            {
            IRValue* pv = (IRValue*)fn.params().get(i);
            if (pv == (IRValue*)0 || isMemTy(pv.ty()))
                continue;
            u32 s = slotOf(pv);
            String* t = pv.ty();
            u32 bv = X86_64.byvalAt(byv, i);
            if (bv != (u32)0 && isAggTy(t))
                {
                if (bv == (u32)16 && (sidx & (u32)1) != (u32)0)
                    sidx = sidx + (u32)1;
                u32 nw = (aggSize(layoutOf(t)) + (u32)7) / (u32)8;
                for (u32 k = (u32)0; k < nw; k = k + (u32)1)
                    {
                    if (hasSlot(pv))
                        {
                        _out.appendFormat("\tmov\trax, [rbp+%lu]\n", (u32)16 + (u32)8 * sidx);
                        _out.appendFormat("\tmov\t[rbp-%lu], rax\n", s - (u32)8 * k);
                        }
                    sidx = sidx + (u32)1;
                    }
                }
            else if (isAggTy(t))
                {
                // A struct by value rides ceil(size/8) consecutive GP argument
                // registers, one 8-byte chunk each, mirroring the caller.
                u32 nregs = (aggSize(layoutOf(t)) + (u32)7) / (u32)8;
                if (ireg + nregs <= iregs.count())
                    {
                    for (u32 k = (u32)0; k < nregs; k = k + (u32)1)
                        {
                        if (hasSlot(pv))
                            _out.appendFormat("\tmov\t[rbp-%lu], %s\n", s - (u32)8 * k,
                                              ((String*)iregs.get(ireg)).cString());
                        ireg = ireg + (u32)1;
                        }
                    }
                else
                    {
                    // Past the registers the caller put it whole on the stack,
                    // its words in order from the next stack slot (#301).
                    for (u32 k = (u32)0; k < nregs; k = k + (u32)1)
                        {
                        if (hasSlot(pv))
                            {
                            _out.appendFormat("\tmov\trax, [rbp+%lu]\n", (u32)16 + (u32)8 * sidx);
                            _out.appendFormat("\tmov\t[rbp-%lu], rax\n", s - (u32)8 * k);
                            }
                        sidx = sidx + (u32)1;
                        }
                    }
                }
            else if (CgCommon.isFloatTy(t) && freg < (u32)8)
                {
                if (hasSlot(pv))
                    _out.appendFormat("\tmov%s\t[rbp-%lu], xmm%lu\n",
                                      IRType.is(t, tyF64) ? "sd" : "ss", s, freg);
                freg = freg + (u32)1;
                }
            else if (CgCommon.isFloatTy(t))
                {
                // Past xmm7 the caller passed it on the stack, in the next
                // slot in parameter order, as an integer past r9 (#313).
                if (hasSlot(pv))
                    {
                    _out.appendFormat("\tmov\trax, [rbp+%lu]\n", (u32)16 + (u32)8 * sidx);
                    _out.appendFormat("\tmov\t[rbp-%lu], rax\n", s);
                    }
                sidx = sidx + (u32)1;
                }
            else if (ireg < iregs.count())
                {
                if (hasSlot(pv))
                    _out.appendFormat("\tmov\t[rbp-%lu], %s\n", s,
                                      ((String*)iregs.get(ireg)).cString());
                ireg = ireg + (u32)1;
                }
            else
                {
                // Overflow: the caller passed it on the stack, above the return
                // address — [rbp+16] first, then +8 each, in parameter order.
                // Slots are at least 8 bytes, so a full 8-byte copy is safe.
                if (hasSlot(pv))
                    {
                    _out.appendFormat("\tmov\trax, [rbp+%lu]\n", (u32)16 + (u32)8 * sidx);
                    _out.appendFormat("\tmov\t[rbp-%lu], rax\n", s);
                    }
                sidx = sidx + (u32)1;
                }
            }
        }

    // Win64: ONE positional counter shared by integers and floats. Position p
    // below 4 is [rcx,rdx,r8,r9][p] or xmm{p}; anything past is on the stack
    // above the caller's mandatory 32-byte shadow store — the first at
    // [rbp+48], then +8 each. A >8-byte struct arrives BY REFERENCE, one
    // positional slot holding a pointer to the caller's copy.
    void spillWin64Params(IRFunc* fn, bool hasSret)
        {
        Array* ireg4 = win64ArgRegs();
        u32 pos = hasSret ? (u32)1 : (u32)0; // rcx is the sret when present
        u32 sstack = (u32)0;
        for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
            {
            IRValue* pv = (IRValue*)fn.params().get(i);
            if (pv == (IRValue*)0 || isMemTy(pv.ty()))
                continue;
            u32 s = slotOf(pv);
            String* t = pv.ty();
            if (isAggTy(t) && aggSize(layoutOf(t)) > (u32)8)
                {
                if (pos < (u32)4)
                    _out.appendFormat("\tmov\trax, %s\n", ((String*)ireg4.get(pos)).cString());
                else
                    _out.appendFormat("\tmov\trax, [rbp+%lu]\n", (u32)48 + (u32)8 * sstack);
                if (pos >= (u32)4)
                    sstack = sstack + (u32)1;
                if (hasSlot(pv))
                    {
                    // rax holds the pointer and r10 the word scratch; neither is
                    // an argument register.
                    u32 q = (aggSize(layoutOf(t)) + (u32)7) / (u32)8;
                    for (u32 k = (u32)0; k < q; k = k + (u32)1)
                        {
                        _out.appendFormat("\tmov\tr10, [rax+%lu]\n", (u32)8 * k);
                        _out.appendFormat("\tmov\t[rbp-%lu], r10\n", s - (u32)8 * k);
                        }
                    }
                pos = pos + (u32)1;
                continue;
                }
            // <=8 bytes: by value
            if (isAggTy(t))
                {
                if (pos < (u32)4)
                    {
                    if (hasSlot(pv))
                        _out.appendFormat("\tmov\t[rbp-%lu], %s\n", s,
                                          ((String*)ireg4.get(pos)).cString());
                    }
                else if (hasSlot(pv))
                    {
                    _out.appendFormat("\tmov\trax, [rbp+%lu]\n", (u32)48 + (u32)8 * sstack);
                    _out.appendFormat("\tmov\t[rbp-%lu], rax\n", s);
                    }
                if (pos >= (u32)4)
                    sstack = sstack + (u32)1;
                pos = pos + (u32)1;
                continue;
                }
            if (CgCommon.isFloatTy(t))
                {
                if (pos < (u32)4)
                    {
                    if (hasSlot(pv))
                        _out.appendFormat("\tmov%s\t[rbp-%lu], xmm%lu\n",
                                          IRType.is(t, tyF64) ? "sd" : "ss", s, pos);
                    }
                else if (hasSlot(pv))
                    {
                    _out.appendFormat("\tmov\trax, [rbp+%lu]\n", (u32)48 + (u32)8 * sstack);
                    _out.appendFormat("\tmov\t[rbp-%lu], rax\n", s);
                    }
                if (pos >= (u32)4)
                    sstack = sstack + (u32)1;
                pos = pos + (u32)1;
                continue;
                }
            if (pos < (u32)4)
                {
                if (hasSlot(pv))
                    _out.appendFormat("\tmov\t[rbp-%lu], %s\n", s,
                                      ((String*)ireg4.get(pos)).cString());
                }
            else if (hasSlot(pv))
                {
                _out.appendFormat("\tmov\trax, [rbp+%lu]\n", (u32)48 + (u32)8 * sstack);
                _out.appendFormat("\tmov\t[rbp-%lu], rax\n", s);
                }
            if (pos >= (u32)4)
                sstack = sstack + (u32)1;
            pos = pos + (u32)1;
            }
        }

    // A homed parameter is seeded from the slot the spill above always wrote;
    // every reader uses the home from here on.
    void seedHomedParams(IRFunc* fn)
        {
        for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
            {
            IRValue* pv = (IRValue*)fn.params().get(i);
            if (pv == (IRValue*)0)
                continue;
            String* home = homeOf(pv);
            if (home == (String*)0 || !hasSlot(pv))
                continue;
            // A float parameter homed in an xmm needs the FP load. `mov xmm9,
            // [rbp-16]` is not an instruction — and the in-house assembler
            // ACCEPTED it rather than refusing, so logical_not_float simply
            // read rubbish for its parameters instead of failing to build.
            if (isXmmHome(home))
                _out.appendFormat("\tmov%s\t%s, [rbp-%lu]\n",
                                  IRType.is(pv.ty(), tyF64) ? "sd" : "ss",
                                  home.cString(), slotOf(pv));
            else
                _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", home.cString(), slotOf(pv));
            }
        }

    static Array* sysvArgRegs(void)
        {
        Array* a = new Array();
        a.add((Object*)String.withCString("rdi"));
        a.add((Object*)String.withCString("rsi"));
        a.add((Object*)String.withCString("rdx"));
        a.add((Object*)String.withCString("rcx"));
        a.add((Object*)String.withCString("r8"));
        a.add((Object*)String.withCString("r9"));
        return a;
        }

    static Array* win64ArgRegs(void)
        {
        Array* a = new Array();
        a.add((Object*)String.withCString("rcx"));
        a.add((Object*)String.withCString("rdx"));
        a.add((Object*)String.withCString("r8"));
        a.add((Object*)String.withCString("r9"));
        return a;
        }

    // ── Division by a constant → a reciprocal multiply ───────────────────
    //
    // Granlund-Montgomery. The reference computes the magic in 2W-bit
    // arithmetic and this language has no 64-bit integer, so the two places
    // that need it are handled directly: 2^W mod d becomes
    // ((2^W - 1) mod d + 1) mod d, and the quotient's doubling carries an
    // overflow FLAG — the loop's only use of it is `q1 < delta` with
    // delta < 2^W, so an overflowed q1 is unconditionally not less. q2 is MEANT
    // to wrap, so its natural u32 wraparound at W=32 is exactly right.
    bool constDivisor(IROperand* op, i32* out)
        {
        i64 c = (i64)0;
        if (!constDivisor64(op, &c))
            return false;
        *out = (i32)c;
        return true;
        }

    bool constDivisor64(IROperand* op, i64* out)
        {
        if (op.kind() == (u8)OPK_IMMI)
            {
            *out = op.imm();
            return true;
            }
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            return false;
        i64 c = (i64)0;
        if (!CgCommon.constThrough(_defOf, op.val(), &c, (u32)0))
            return false;
        *out = c;
        return true;
        }

    Map* _defOf;

    IRInsn* defInsnFor(IRValue* v)
        {
        if (_defOf == (Map*)0)
            return (IRInsn*)0;
        Object* o = _defOf.get((Hashable*)v);
        return o == (Object*)0 ? (IRInsn*)0 : (IRInsn*)o;
        }

    // AVX-512 code has 32 vector registers, and the homing pool offers xmm2-15
    // at most. A float constant left in a slot is read from memory by every
    // use: perlin's fade multiply-adds read one from [rbp-320] in the octave
    // loop (#24). Such a constant whose every use is a scalar add, subtract,
    // multiply or divide, forms EVEX encodes with xmm16-31, gets one of those
    // registers to itself for the whole function, in print order, past the
    // ones its vectors use. Only in a function with no call, since xmm16-31
    // are caller-saved on every ABI; only f32 (an f64 needs vmovq). As the
    // reference's homeHighConstants.
    void homeHighConstants(IRFunc* fn)
        {
        if (!_avx512Ok || _homing == (Homing*)0)
            return;
        Map* bad = new Map();
        Map* used = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                hcMark((IRInsn*)bb.phis().get(i), bad, used, false);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (IROp.has(n.opc(), OPF_CLOBBERS))
                    return;
                bool ok = n.isOp(opFAdd) || n.isOp(opFSub) || n.isOp(opFMul) || n.isOp(opFDiv);
                hcMark(n, bad, used, ok);
                }
            if (bb.term() != (IRInsn*)0)
                {
                if (IROp.has(bb.term().opc(), OPF_CLOBBERS))
                    return;
                hcMark(bb.term(), bad, used, false);
                }
            }
        // The high registers this function's vectors already use.
        u32 taken = (u32)0;
        if (_vec != (Map*)0)
            {
            Array* vr = _vec.allValues();
            for (u32 i = (u32)0; i < vr.count(); i = i + (u32)1)
                {
                String* r = (String*)vr.get(i);
                if (r.byteLength() != (u32)5)
                    continue;
                u32 k = (u32)(r.byteAt((u32)3) - (u8)'0') * (u32)10 + (u32)(r.byteAt((u32)4) - (u8)'0');
                if (k >= (u32)16 && k <= (u32)31)
                    taken = taken | ((u32)1 << (k - (u32)16));
                }
            }
        u32 next = (u32)0;
        Array* order = fn.valuesInPrintOrder();
        for (u32 i = (u32)0; i < order.count() && next < (u32)16; i = i + (u32)1)
            {
            IRValue* v = (IRValue*)order.get(i);
            if (v == (IRValue*)0 || !IRType.is(v.ty(), tyF32) || homeOf(v) != (String*)0)
                continue;
            if (bad.get((Hashable*)v) != (Object*)0 || used.get((Hashable*)v) == (Object*)0)
                continue;
            IRInsn* d = (IRInsn*)_defOf.get((Hashable*)v);
            if (d == (IRInsn*)0 || !d.isOp(opConst) || d.ops().count() < (u32)1
                || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_IMMF)
                continue;
            while (next < (u32)16 && (taken & ((u32)1 << next)) != (u32)0)
                next = next + (u32)1;
            if (next >= (u32)16)
                break;
            _homing.setHome(v.pid(), String.withFormat("xmm%lu", (u32)16 + next));
            next = next + (u32)1;
            }
        }

    // The values an instruction reads: each is marked used, and bad unless
    // the instruction is one that may read it from xmm16-31.
    static void hcMark(IRInsn* n, Map* bad, Map* used, bool ok)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                continue;
            used.set((Hashable*)o.val(), (Object*)o.val());
            if (!ok)
                bad.set((Hashable*)o.val(), (Object*)o.val());
            }
        }

    void buildDefOf(IRFunc* fn)
        {
        _defOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            noteDefs(bb.phis());
            noteDefs(bb.insns());
            if (bb.term() != (IRInsn*)0 && bb.term().res() != (IRValue*)0)
                _defOf.set((Hashable*)bb.term().res(), (Object*)bb.term());
            }
        }

    void noteDefs(Array* list)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)list.get(i);
            if (n.res() != (IRValue*)0)
                _defOf.set((Hashable*)n.res(), (Object*)n);
            }
        }

    void emitMagicUnsigned(IRInsn* n, i32 dC, bool rem)
        {
        u32 M = (u32)0;
        u32 addInd = (u32)0;
        u32 sh = (u32)0;
        CgCommon.magicU((u32)dC, (u32)32, &M, &addInd, &sh);
        IROperand* x = (IROperand*)n.ops().get((u32)0);
        loadExt(x, (u8)'a', false, (u32)4);
        _out.appendFormat("\tmov\tecx, %lu\n", M);
        _out.appendCString("\tmul\tecx\n"); // edx = mulhu(x, M)
        if (addInd == (u32)0)
            {
            if (sh > (u32)0)
                _out.appendFormat("\tshr\tedx, %lu\n", sh);
            }
        else
            {
            // The magic overflowed W bits, so the quotient is t + ((x−t) >> 1),
            // then shifted by s−1.
            loadExt(x, (u8)'a', false, (u32)4);
            _out.appendCString("\tsub\teax, edx\n");
            _out.appendCString("\tshr\teax, 1\n");
            _out.appendCString("\tadd\tedx, eax\n");
            if (sh > (u32)1)
                _out.appendFormat("\tshr\tedx, %lu\n", sh - (u32)1);
            }
        // r = x − q*d
        if (rem)
            {
            _out.appendFormat("\timul\tecx, edx, %ld\n", dC);
            loadExt(x, (u8)'a', false, (u32)4);
            _out.appendCString("\tsub\teax, ecx\n");
            store((u8)'a', n.res());
            }
        else
            {
            store((u8)'d', n.res());
            }
        }

    void emitMagicSigned(IRInsn* n, i32 dC, bool rem)
        {
        i32 Ms = (i32)0;
        u32 sh = (u32)0;
        CgCommon.magicS(dC, &Ms, &sh);
        IROperand* x = (IROperand*)n.ops().get((u32)0);
        loadExt(x, (u8)'a', true, (u32)4);
        _out.appendFormat("\tmov\tecx, %lu\n", (u32)Ms);
        _out.appendCString("\timul\tecx\n"); // edx = mulhs(x, M)
        // The magic's sign disagreeing with the divisor's leaves the high part
        // one x short (or long) — corrected before the shift.
        if (dC > (i32)0 && Ms < (i32)0)
            {
            loadExt(x, (u8)'a', true, (u32)4);
            _out.appendCString("\tadd\tedx, eax\n");
            }
        if (dC < (i32)0 && Ms > (i32)0)
            {
            loadExt(x, (u8)'a', true, (u32)4);
            _out.appendCString("\tsub\tedx, eax\n");
            }
        if (sh > (u32)0)
            _out.appendFormat("\tsar\tedx, %lu\n", sh);
        _out.appendCString("\tmov\teax, edx\n"); // + the sign bit
        _out.appendCString("\tshr\teax, 31\n");
        _out.appendCString("\tadd\tedx, eax\n");
        if (rem)
            {
            _out.appendFormat("\timul\tecx, edx, %ld\n", dC);
            loadExt(x, (u8)'a', true, (u32)4);
            _out.appendCString("\tsub\teax, ecx\n");
            store((u8)'a', n.res());
            }
        else
            {
            store((u8)'d', n.res());
            }
        }

    // r = x - q*d for a 64-bit remainder, q in rdx: d in an imul immediate
    // when it fits 32 signed bits, else in rcx.
    void emitRem64(IROperand* x, i64 d, bool sgn, IRValue* res)
        {
        if (d >= (i64)0 - (i64)2147483648 && d <= (i64)2147483647)
            _out.appendFormat("\timul\trcx, rdx, %lld\n", d);
        else
            {
            _out.appendFormat("\tmovabs\trcx, %lld\n", d);
            _out.appendCString("\timul\trcx, rdx\n");
            }
        loadExt(x, (u8)'a', sgn, (u32)8);
        _out.appendCString("\tsub\trax, rcx\n");
        store((u8)'a', res);
        }

    // Unsigned 64-bit division by a constant (#309).
    void emitMagicUnsigned64(IRInsn* n, u64 d, bool rem)
        {
        u64 M = (u64)0;
        u32 addInd = (u32)0;
        u32 sh = (u32)0;
        CgCommon.magicU64(d, &M, &addInd, &sh);
        IROperand* x = (IROperand*)n.ops().get((u32)0);
        loadExt(x, (u8)'a', false, (u32)8);
        _out.appendFormat("\tmovabs\trcx, %llu\n", M);
        _out.appendCString("\tmul\trcx\n"); // rdx = mulhu(x, M)
        if (addInd == (u32)0)
            {
            if (sh > (u32)0)
                _out.appendFormat("\tshr\trdx, %lu\n", sh);
            }
        else
            {
            loadExt(x, (u8)'a', false, (u32)8);
            _out.appendCString("\tsub\trax, rdx\n");
            _out.appendCString("\tshr\trax, 1\n");
            _out.appendCString("\tadd\trdx, rax\n");
            if (sh > (u32)1)
                _out.appendFormat("\tshr\trdx, %lu\n", sh - (u32)1);
            }
        if (rem)
            emitRem64(x, (i64)d, false, n.res());
        else
            store((u8)'d', n.res());
        }

    // Signed 64-bit division by a constant (#309).
    void emitMagicSigned64(IRInsn* n, i64 dC, bool rem)
        {
        i64 Ms = (i64)0;
        u32 sh = (u32)0;
        CgCommon.magicS64(dC, &Ms, &sh);
        IROperand* x = (IROperand*)n.ops().get((u32)0);
        loadExt(x, (u8)'a', true, (u32)8);
        _out.appendFormat("\tmovabs\trcx, %lld\n", Ms);
        _out.appendCString("\timul\trcx\n"); // rdx = mulhs(x, M)
        if (dC > (i64)0 && Ms < (i64)0)
            {
            loadExt(x, (u8)'a', true, (u32)8);
            _out.appendCString("\tadd\trdx, rax\n");
            }
        if (dC < (i64)0 && Ms > (i64)0)
            {
            loadExt(x, (u8)'a', true, (u32)8);
            _out.appendCString("\tsub\trdx, rax\n");
            }
        if (sh > (u32)0)
            _out.appendFormat("\tsar\trdx, %lu\n", sh);
        _out.appendCString("\tmov\trax, rdx\n");
        _out.appendCString("\tshr\trax, 63\n");
        _out.appendCString("\tadd\trdx, rax\n");
        if (rem)
            emitRem64(x, dC, true, n.res());
        else
            store((u8)'d', n.res());
        }

    // ── Floating point (SSE) ─────────────────────────────────────────────
    //
    // Floats live in frame slots and move through xmm0/xmm1 — they are never
    // homed, since the allocator is handed an empty FP pool.
    // Move a value between its HOME register and a GP register, choosing the
    // cross-file instruction when the home is an xmm one. `mov ecx, xmm9` is
    // not an instruction: between the integer and FP files it is movd (32) or
    // movq (64). Floats are homed now, and a Load or Store of float BITS still
    // goes through a GP register, so both directions occur.
    bool isXmmHome(String* r)
        {
        return r != (String*)0 && r.hasPrefix(String.withCString("xmm"));
        }

    void movFromHome(String* home, u32 w, String* dst)
        {
        if (isXmmHome(home))
            _out.appendFormat("\t%s\t%s, %s\n", w >= (u32)8 ? "movq" : "movd",
                              dst.cString(), home.cString());
        else
            _out.appendFormat("\tmov\t%s, %s\n", dst.cString(), regView(home, w).cString());
        }

    void movIntoHome(String* home, u32 w, String* src)
        {
        if (isXmmHome(home))
            _out.appendFormat("\t%s\t%s, %s\n", w >= (u32)8 ? "movq" : "movd",
                              home.cString(), src.cString());
        else
            _out.appendFormat("\tmov\t%s, %s\n", regView(home, w).cString(), src.cString());
        }

    // Emit a load of `memop` STRAIGHT into the value's home register, and answer
    // true, when that is safe. Staging a load through a scratch register and then
    // copying it to the home is a wasted instruction on the most common
    // instruction there is — `mov dl, [rbx+rsi]` immediately followed by
    // `mov r8b, dl` — and it sits in the hot loop of every indexed access, which
    // is where `sieve` and `mem_copy` spend their time.
    //
    // Two cases are NOT safe and fall back to the staging form:
    //   * an xmm home, where the instruction is a movd/movq rather than a mov;
    //   * an address that itself names the home register, because writing the
    //     home would destroy the address before the read. That covers a folded
    //     operand left in rax/rcx by foldedMemOp, and the plain `[rax]` form.
    bool loadHome(IRValue* res, String* memop, u32 w)
        {
        String* home = homeOf(res);
        if (home == (String*)0)
            return false;
        if (isXmmHome(home))
            return false;
        // A home the address names is fine: one mov reads its address before
        // it writes (sort_small, 2026-11-02). A byte or halfword is
        // zero-extended into the whole register (no partial-register merge).
        // As the original.
        if (w == (u32)1 || w == (u32)2)
            _out.appendFormat("\tmovzx\t%s, %s ptr %s\n", regView(home, (u32)4).cString(), w == (u32)1 ? "byte" : "word", memop.cString());
        else
            _out.appendFormat("\tmov\t%s, %s\n", regView(home, w).cString(), memop.cString());
        return true;
        }

    // A float Const whose bits are +0.0 (all zero).
    // An immediate float whose bits are all zero (+0.0).
    static bool isZeroFpHex(IROperand* k)
        {
        if (k.fpHex() == (String*)0 || k.fpHex().byteLength() != (u32)16)
            return false;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            if (k.fpHex().byteAt(i) != (u8)48)
                return false;
        return true;
        }

    static bool isPosZeroConst(IRInsn* n)
        {
        if (!n.isOp(opConst) || n.res() == (IRValue*)0 || n.ops().count() < 1)
            return false;
        if (!IRType.is(n.res().ty(), tyF32) && !IRType.is(n.res().ty(), tyF64))
            return false;
        IROperand* k = (IROperand*)n.ops().get((u32)0);
        if (k.kind() != (u8)OPK_IMMF || k.fpHex() == (String*)0 || k.fpHex().byteLength() != (u32)16)
            return false;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            if (k.fpHex().byteAt(i) != (u8)48)
                return false;
        return true;
        }

    void loadF(IROperand* op, String* xmm)
        {
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            {
            _out.appendFormat("\txorps\t%s, %s\n", xmm.cString(), xmm.cString());
            return;
            }
        // A HOMED float never has its slot written, so reading the slot here
        // would read whatever was in it before the value was homed.
        String* fh = homeOf(op.val());
        if (isXmmHome(fh))
            {
            if (!fh.equals(xmm))
                _out.appendFormat("\tmovaps\t%s, %s\n", xmm.cString(), fh.cString());
            return;
            }
        // A +0.0 constant is made, not read back from its slot: xorps is a
        // zeroing idiom the core retires without a load (C perlin's
        // `0.0f - u`, four reloads a pass, #24).
        if (!hasSlot(op.val()) || (_fZero != (Map*)0 && _fZero.get((Hashable*)Number.withU32(op.val().pid())) != (Object*)0))
            {
            _out.appendFormat("\txorps\t%s, %s\n", xmm.cString(), xmm.cString());
            return;
            }
        _out.appendFormat("\tmov%s\t%s, [rbp-%lu]\n",
                          IRType.is(op.val().ty(), tyF64) ? "sd" : "ss",
                          xmm.cString(), slotOf(op.val()));
        }

    void storeF(String* xmm, IRValue* res)
        {
        if (res == (IRValue*)0)
            return;
        String* fh = homeOf(res);
        if (isXmmHome(fh))
            {
            if (!fh.equals(xmm))
                _out.appendFormat("\tmovaps\t%s, %s\n", fh.cString(), xmm.cString());
            return;
            }
        if (!hasSlot(res))
            return;
        _out.appendFormat("\tmov%s\t[rbp-%lu], %s\n",
                          IRType.is(res.ty(), tyF64) ? "sd" : "ss",
                          slotOf(res), xmm.cString());
        }

    // Every float op used to stage through the xmm0/xmm1 scratch pair even when
    // both operands were already homed — 35 register-to-register movaps around
    // 8 arithmetic instructions in float_math's loop, where arm64 emits none.
    // Emitting straight into the result's home collapses that: loadF into a
    // register the value already occupies emits nothing, and storeF back out
    // of it likewise. The one hazard is a two-operand form whose destination
    // is ALSO where the second operand lives; that falls back to the scratch.
    String* fdstFor(IRValue* res, IROperand* other, IROperand* first)
        {
        String* h = homeOf(res);
        if (!isXmmHome(h))
            return String.withCString("xmm0");
        if (other != (IROperand*)0 && other.kind() == (u8)OPK_USE && other.val() != (IRValue*)0)
            {
            // The same VALUE in both operands (x*x) is safe: the read happens
            // from the destination, which still holds it.
            bool sameValue = first != (IROperand*)0 && first.kind() == (u8)OPK_USE
                             && first.val() == other.val();
            String* oh = homeOf(other.val());
            if (!sameValue && isXmmHome(oh) && oh.equals(h))
                return String.withCString("xmm0");
            }
        return h;
        }

    // The second operand's own home when it has one — no copy needed —
    // otherwise load it into the xmm1 scratch and use that.
    String* fsrcFor(IROperand* op)
        {
        if (op != (IROperand*)0 && op.kind() == (u8)OPK_USE && op.val() != (IRValue*)0)
            {
            String* h = homeOf(op.val());
            if (isXmmHome(h))
                return h;
            }
        String* x1 = String.withCString("xmm1");
        loadF(op, x1);
        return x1;
        }

    // A float value's own home when it has one, else the xmm0 scratch. Used by
    // Store, where xmm0 is free (unlike a binary op, whose first operand may
    // already be sitting there).
    String* fsrcForStore(IROperand* op)
        {
        if (op != (IROperand*)0 && op.kind() == (u8)OPK_USE && op.val() != (IRValue*)0)
            {
            String* h = homeOf(op.val());
            if (isXmmHome(h))
                return h;
            }
        String* x0 = String.withCString("xmm0");
        loadF(op, x0);
        return x0;
        }

    void emitFBin(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        bool d = IRType.is(n.res().ty(), tyF64);
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        u16 op = n.opc();
        // The operands stay in their order even where b already sits in the
        // result's home: with two NaNs, SSE returns the destination's, so
        // swapping them made a + b's NaN depend on register allocation, and so
        // on -O (#726). arm64 returns the first operand's; so does this now.
        // fdstFor computes in the scratch then, at the cost of a move.
        String* D = fdstFor(n.res(), o1, o0);
        // An avx function writes the result's own home in one three-operand
        // instruction, which reads both sources before it writes, the
        // operands still in their order: no trip through the xmm0 scratch
        // and back when b sits in that home (perlin's lerps, #24).
        String* H = homeOf(n.res());
        String* A = (String*)0;
        if (_vexOk && D.equals(String.withCString("xmm0")) && isXmmHome(H) && !H.equals(D))
            {
            A = o0.kind() == (u8)OPK_USE && o0.val() != (IRValue*)0 && isXmmHome(homeOf(o0.val()))
                ? homeOf(o0.val()) : (String*)0;
            if (A == (String*)0)
                {
                A = D;
                loadF(o0, A);
                }
            D = H;
            }
        else
            loadF(o0, D);
        // A second operand left in its slot is read from there, as SSE
        // allows, rather than through the xmm1 scratch.
        String* S;
        if (o1.kind() == (u8)OPK_USE && o1.val() != (IRValue*)0 && !isXmmHome(homeOf(o1.val()))
            && hasSlot(o1.val()))
            S = String.withFormat("[rbp-%lu]", slotOf(o1.val()));
        else
            S = fsrcFor(o1);
        String* mn = op == opFAdd ? String.withCString("add")
                                                           : (op == opFSub ? String.withCString("sub")
                                                                                                    : (op == opFMul ? String.withCString("mul")
                                                                                                                                             : String.withCString("div")));
        if (A != (String*)0)
            _out.appendFormat("\tv%s%s\t%s, %s, %s\n", mn.cString(), d ? "sd" : "ss",
                              D.cString(), A.cString(), S.cString());
        else
            _out.appendFormat("\t%s%s\t%s, %s\n", mn.cString(), d ? "sd" : "ss",
                              D.cString(), S.cString());
        storeF(D, n.res());
        }

    // Negation is 0 − x, which keeps the sign of a zero right without needing a
    // sign-mask constant in memory.
    void emitFNeg(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        bool d = IRType.is(n.res().ty(), tyF64);
        // Flip the sign bit: all-ones shifted left to leave only the sign,
        // then xor. `0 - x` was wrong for x = +0.0, which gave +0.0 rather
        // than -0.0 (bug 525). The operand goes to the scratch FIRST, so
        // building the mask cannot destroy it when result and operand share
        // a home.
        loadF((IROperand*)n.ops().get((u32)0), String.withCString("xmm0"));
        String* Dn = homeOf(n.res());
        if (!isXmmHome(Dn) || Dn.equals(String.withCString("xmm0")))
            Dn = String.withCString("xmm1");
        _out.appendFormat("\tpcmpeqd\t%s, %s\n", Dn.cString(), Dn.cString());
        _out.appendFormat("\t%s\t%s, %d\n", d ? "psllq" : "pslld", Dn.cString(), d ? (i32)63 : (i32)31);
        _out.appendFormat("\txorps\t%s, xmm0\n", Dn.cString());
        storeF(Dn, n.res());
        }

    void emitFSqrt(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        bool d = IRType.is(n.res().ty(), tyF64);
        String* Sq = fsrcFor((IROperand*)n.ops().get((u32)0));
        String* Dq = fdstFor(n.res(), (IROperand*)0, (IROperand*)0);
        _out.appendFormat("\tsqrt%s\t%s, %s\n", d ? "sd" : "ss", Dq.cString(), Sq.cString());
        storeF(Dq, n.res());
        }

    void emitIntToFp(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        bool d = IRType.is(n.res().ty(), tyF64);
        IROperand* src = (IROperand*)n.ops().get((u32)0);
        u32 w = (src.kind() == (u8)OPK_USE && widthOfValue(src.val()) >= (u32)8) ? (u32)8 : (u32)4;
        string sfx = d ? "sd" : "ss";
        // cvtsi2* reads a SIGNED register, so a signed source must be
        // sign-extended — zero-extending would turn a negative i8 into a large
        // positive integer.
        // Into the result's own xmm home where it has one (perlin's floor
        // paid a movaps out of xmm0 for each); the u64 form works in xmm0.
        bool sint = n.isOp(opSIToFp);
        String* D = sint || w < (u32)8 ? fdstFor(n.res(), (IROperand*)0, (IROperand*)0) : String.withCString("xmm0");
        if (sint)
            {
            loadExt(src, (u8)'a', true, w);
            // Zeroed first: cvtsi2* writes only the low element and keeps the
            // rest of D, so it waits on D's last writer, an unrelated chain of
            // float maths. xorps D, D is a zero idiom the CPU executes for free
            // (perlin's floor, 2026-10-27: the avx2 copy's hottest instructions
            // in IBS samples, 2.3x the base copy's back-end stalls).
            _out.appendFormat("\txorps\t%s, %s\n", D.cString(), D.cString());
            _out.appendFormat("\tcvtsi2%s\t%s, %s\n", sfx, D.cString(), reg((u8)'a', w).cString());
            }
        else
            {
            // AVX-512 converts a u32 as it is, from its own register: no
            // zero-extending copy into rax first (perlin's floor, #24).
            String* uh = _avx512Ok && src.kind() == (u8)OPK_USE && src.val() != (IRValue*)0
                         && widthOfValue(src.val()) == (u32)4 ? homeOf(src.val()) : (String*)0;
            if (uh != (String*)0 && !isXmmHome(uh) && !D.equals(String.withCString("xmm0")))
                _out.appendFormat("\txorps\t%s, %s\n\tvcvtusi2%s\t%s, %s, %s\n", D.cString(), D.cString(), sfx,
                                  D.cString(), D.cString(), regView(uh, (u32)4).cString());
            else
                {
                loadZX(src, (u8)'a');
                if (w < (u32)8)
                    _out.appendFormat("\txorps\t%s, %s\n\tcvtsi2%s\t%s, rax\n", D.cString(), D.cString(), sfx, D.cString());
                else
                    emitUintToFp(sfx, w);
                }
            }
        storeF(D, n.res());
        }

    // An unsigned integer, zero-extended into rax, to a float in xmm0.
    // cvtsi2* reads a SIGNED register. Narrower than 64 bits, the
    // zero-extended value is a non-negative i64 (read as an i32, a u32 of
    // 3000000000 was -1294967296). A u64 with its top bit set is halved, the
    // dropped bit kept as a sticky bit so the one rounding is still to
    // nearest, converted and doubled; the doubling is added through a mask,
    // so there is no branch.
    void emitUintToFp(string sfx, u32 w)
        {
        if (w < (u32)8)
            {
            _out.appendFormat("\txorps\txmm0, xmm0\n\tcvtsi2%s\txmm0, rax\n", sfx);
            return;
            }
        _out.appendCString("\tmov\trcx, rax\n\tshr\trcx, 1\n\tmov\tedx, eax\n\tand\tedx, 1\n");
        _out.appendCString("\tor\trcx, rdx\n\ttest\trax, rax\n\tcmovns\trcx, rax\n");
        _out.appendFormat("\txorps\txmm0, xmm0\n\tcvtsi2%s\txmm0, rcx\n\tsar\trax, 63\n\tmovq\txmm1, rax\n", sfx);
        _out.appendFormat("\tandps\txmm1, xmm0\n\tadd%s\txmm0, xmm1\n", sfx);
        }

    // A float in xmm0 to an integer in rax (LANGUAGE-SPEC §3.1: a NaN or a
    // value out of the destination's range is 0). cvtt* converts to a SIGNED
    // integer and gives the "integer indefinite" INT_MIN for anything it
    // cannot represent.
    //
    //   narrower than 64 bits  convert at 64 bits and keep the result only
    //                          when the destination holds it, as arm64 does.
    //                          The 32-bit form took every u32 from 2^31 up to
    //                          0, and an i8 or u8 kept the low byte of 300.
    //   i64                    the indefinite value is 0, except for -2^63
    //                          itself, which it also spells.
    //   u64                    a value from 2^63 up is converted less 2^63 and
    //                          the top bit put back; a negative one is 0.
    //
    // Clobbers rcx, rdx and xmm1; xmm0 is the scratch copy of the operand
    // (narrower than 64 bits it is read from its own home, not written). NOT r11:
    // the allocator homes values there, and a u64 conversion that put 2^63 in it
    // overwrote the previous unrolled copy's result (`btc` flips the bit instead).
    void emitFpToInt(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* src = (IROperand*)n.ops().get((u32)0);
        bool d = src.kind() == OPK_USE && src.val() != (IRValue*)0 && IRType.is(src.val().ty(), tyF64);
        u32 rw = widthOfValue(n.res());
        bool sgn = n.isOp(opFpToSI);
        string sfx = d ? "sd" : "ss";
        // UNCHECKED (C's casts, whose out-of-range result is undefined): the
        // conversion alone, its low bits the result, as GCC and clang emit.
        // A u64 keeps its handling of 2^63 and up, which are in range.
        bool unchecked = n.pred() != (String*)0 && n.pred().equals(String.withCString("unchecked"));
        if (unchecked && (rw < (u32)8 || sgn))
            {
            String* S = fsrcForStore(src);
            _out.appendFormat("\tcvtt%s2si\trax, %s\n", sfx, S.cString());
            store((u8)'a', n.res());
            return;
            }
        // An out-of-range conversion saturates to the type's end, and NaN
        // gives 0 (owner, 2026-12-01). cvtt* gives one "indefinite" value
        // (-2^63) for NaN and for anything out of its range: the fix-ups test
        // the value itself, in xmm0. As the reference.
        loadF(src, String.withCString("xmm0"));
        if (rw < (u32)8)
            {
            // Narrower than 64 bits: converted at 64 bits (exact below 2^63),
            // and kept when its low bits, extended back, are the whole value,
            // as 1.0.3 tested it. Otherwise (out of the type's range, or the
            // indefinite value cvtt* gives for NaN and |x| >= 2^63) the
            // type's end on the value's side, or 0 for NaN, off the hot path.
            i64 hi = sgn ? (rw == (u32)1 ? (i64)127 : rw == (u32)2 ? (i64)32767 : (i64)2147483647)
                         : (rw == (u32)1 ? (i64)255 : rw == (u32)2 ? (i64)65535 : (i64)4294967295);
            i64 lo = sgn ? (rw == (u32)1 ? (i64)-128 : rw == (u32)2 ? (i64)-32768 : (i64)-2147483648) : (i64)0;
            _fiN = _fiN + (u32)1;
            String* nm = safeSym(_fn.name());
            _out.appendFormat("\tcvtt%s2si\trax, xmm0\n", sfx);
            if (sgn)
                _out.appendCString(rw == (u32)1 ? "\tmovsx\trcx, al\n" : rw == (u32)2 ? "\tmovsx\trcx, ax\n" : "\tmovsxd\trcx, eax\n");
            else
                _out.appendCString(rw == (u32)1 ? "\tmovzx\tecx, al\n" : rw == (u32)2 ? "\tmovzx\tecx, ax\n" : "\tmov\tecx, eax\n");
            _out.appendFormat("\tcmp\trax, rcx\n\tje\t.L%s_fi_%lu\n", nm.cString(), _fiN);
            _out.appendFormat("\txorps\txmm1, xmm1\n\tucomi%s\txmm0, xmm1\n\tmov\trax, %ld\n", sfx, lo);
            _out.appendFormat(hi > (i64)2147483647 ? "\tmov\tecx, %ld\n" : "\tmov\trcx, %ld\n", hi);
            _out.appendFormat("\tcmova\trax, rcx\n\tmov\tecx, 0\n\tcmovp\trax, rcx\n.L%s_fi_%lu:\n", nm.cString(), _fiN);
            store((u8)'a', n.res());
            return;
            }
        // 2^63 in the source's format, into xmm1.
        if (d)
            _out.appendCString("\tmovabs\trcx, 0x43E0000000000000\n\tmovq\txmm1, rcx\n");
        else
            _out.appendCString("\tmov\tecx, 0x5F000000\n\tmovd\txmm1, ecx\n");
        if (sgn)
            {
            // -2^63 and below are the indefinite value already; 2^63 and up
            // the maximum; NaN 0.
            _out.appendFormat("\tcvtt%s2si\trax, xmm0\n", sfx);
            _out.appendFormat("\tucomi%s\txmm0, xmm1\n\tmovabs\trcx, 0x7FFFFFFFFFFFFFFF\n\tcmovae\trax, rcx\n", sfx);
            _out.appendFormat("\txor\tecx, ecx\n\tucomi%s\txmm0, xmm0\n\tcmovp\trax, rcx\n", sfx);
            store((u8)'a', n.res());
            return;
            }
        // u64: below 2^63 directly (a negative or NaN gives the indefinite
        // value, negative: 0); from 2^63 less 2^63, with the top bit set
        // again; 2^64 and up the maximum.
        _out.appendFormat("\tucomi%s\txmm0, xmm1\n\tsetae\tdl\n", sfx);
        _out.appendFormat("\tcvtt%s2si\trax, xmm0\n", sfx);
        _out.appendCString("\txor\tecx, ecx\n\ttest\trax, rax\n\tcmovs\trax, rcx\n");
        _out.appendFormat("\tsub%s\txmm0, xmm1\n\tcvtt%s2si\trcx, xmm0\n", sfx, sfx);
        _out.appendCString("\tbtc\trcx, 63\n");
        _out.appendCString("\ttest\tdl, dl\n\tcmovne\trax, rcx\n");
        _out.appendFormat("\tucomi%s\txmm0, xmm1\n\tmov\trcx, -1\n\tcmovae\trax, rcx\n", sfx);
        store((u8)'a', n.res());
        }

    void emitFpConvert(IRInsn* n, bool widen)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        // An f16 pattern (a U16) to f32 and back: F16C, only ever made under a
        // fixed AVX2 or AVX-512 level (pack-native, float sizes F5a); to f16
        // rounds to nearest even (immediate 0). As the reference.
        IROperand* h0 = (IROperand*)n.ops().get(0);
        if (widen && h0.kind() == OPK_USE && h0.val() != (IRValue*)0 && IRType.is(h0.val().ty(), tyU16))
            {
            loadZX(h0, (u8)'a');
            String* Dh = fdstFor(n.res(), (IROperand*)0, (IROperand*)0);
            _out.appendFormat("\tvmovd\txmm0, eax\n\tvcvtph2ps\t%s, xmm0\n", Dh.cString());
            storeF(Dh, n.res());
            return;
            }
        if (!widen && IRType.is(n.res().ty(), tyU16))
            {
            String* Sh = fsrcFor(h0);
            _out.appendFormat("\tvcvtps2ph\txmm0, %s, 0\n\tvmovd\teax, xmm0\n", Sh.cString());
            store((u8)'a', n.res());
            return;
            }
        String* Sc = fsrcFor((IROperand*)n.ops().get((u32)0));
        String* Dc = fdstFor(n.res(), (IROperand*)0, (IROperand*)0);
        _out.appendFormat("\t%s\t%s, %s\n", widen ? "cvtss2sd" : "cvtsd2ss",
                          Dc.cString(), Sc.cString());
        storeF(Dc, n.res());
        }

    // ucomis* sets CF and ZF like an UNSIGNED compare, so seta/setae are the
    // ordered > and >= (a NaN gives false); the < and <= forms swap their
    // operands to reuse them.
    void emitFCmp(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        bool d = o0.kind() == OPK_USE && o0.val() != (IRValue*)0 && IRType.is(o0.val().ty(), tyF64);
        String* p = n.pred();
        bool swap = p != (String*)0 && (p.equals(String.withCString("OLT")) || p.equals(String.withCString("OLE")));
        loadF((IROperand*)n.ops().get(swap ? (u32)1 : (u32)0), String.withCString("xmm0"));
        loadF((IROperand*)n.ops().get(swap ? (u32)0 : (u32)1), String.withCString("xmm1"));
        _out.appendFormat("\tucomi%s\txmm0, xmm1\n", d ? "sd" : "ss");
        // An unordered compare (a NaN operand) sets ZF, PF and CF together,
        // so ZF alone reads as "equal". == also needs PF clear, and != is
        // true when PF is set (bug 526). seta/setae already need CF clear.
        if (p != (String*)0 && p.equals(String.withCString("OEQ")))
            _out.appendCString("\tsete\tal\n\tsetnp\tcl\n\tand\tal, cl\n");
        else if (p != (String*)0 && p.equals(String.withCString("ONE")))
            _out.appendCString("\tsetne\tal\n\tsetp\tcl\n\tor\tal, cl\n");
        else if (p != (String*)0 && (p.equals(String.withCString("OGE")) || p.equals(String.withCString("OLE"))))
            _out.appendCString("\tsetae\tal\n");
        else
            _out.appendCString("\tseta\tal\n");
        _out.appendCString("\tmovzx\teax, al\n");
        store((u8)'a', n.res());
        }

    // ── SIMD (SSE) ───────────────────────────────────────────────────────
    //
    // Vector values are loop-local, so disjoint vectorised loops REUSE
    // registers. The pool is xmm2-xmm15, all caller-saved on System V — and a
    // vectorised loop body contains no calls by construction, so no prologue
    // save is needed. xmm0 and xmm1 stay free as the shuffle scratch the
    // reductions and unsigned compares need.
    Map* _vec;      // a vector value -> its register
    Map* _vecClass; // a vector value -> its coalescing class

    String* vecOf(IRValue* v)
        {
        if (_vec == (Map*)0 || v == (IRValue*)0)
            return (String*)0;
        Object* o = _vec.get((Hashable*)v);
        return o == (Object*)0 ? (String*)0 : (String*)o;
        }

    // The lane type a Vec(T) carries.
    static String* laneOf(String* t)
        {
        if (!isVecTy(t))
            return (String*)0;
        u32 depth = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1)
            {
            u8 c = t.byteAt(i);
            if (c == (u8)'(')
                depth = depth + (u32)1;
            else if (c == (u8)')')
                {
                if (depth == (u32)0)
                    return t.substringBytes((u32)4, i - (u32)4);
                depth = depth - (u32)1;
                }
            else if (c == (u8)',' && depth == (u32)0)
                return t.substringBytes((u32)4, i - (u32)4);
            }
        return (String*)0;
        }

    void emitVLoad(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        if (_vlFold.get((Hashable*)n.res()) != (Object*)0)
            return; // its reader reads the memory (computeVecLoadFolds)
        String* d = vecOf(n.res());
        if (d == (String*)0)
            return;
        // A folded address is the memory operand itself.
        String* memop = vecMemOp((IROperand*)n.ops().get((u32)0));
        bool flt = CgCommon.isFloatTy(laneOf(n.res().ty()));
        bool W = isYmm(d);
        if (isZmm(d))
            {
            // EVEX moves name their element size; an unmasked one ignores it.
            _out.appendFormat("\t%s\t%s, zmmword ptr %s\n", flt ? "vmovups" : "vmovdqu32", d.cString(), memop.cString());
            return;
            }
        _out.appendFormat("\t%s%s\t%s, %s%s\n", W ? "v" : "", flt ? "movups" : "movdqu",
                          d.cString(), W ? "ymmword ptr " : "", memop.cString());
        }

    // The memory operand a Load reads: its folded address, a homed pointer as
    // it is, or the pointer loaded into rax.
    String* loadMemOp(IRInsn* ld)
        {
        IROperand* p = (IROperand*)ld.ops().get((u32)0);
        if (p.kind() == OPK_USE && isFolded(p.val()) && !((IRInsn*)_fold.get((Hashable*)p.val())).isOp(opLoad))
            return foldedMemOp((IRInsn*)_fold.get((Hashable*)p.val()));
        String* ph = p.kind() == (u8)OPK_USE ? homeOf(p.val()) : (String*)0;
        if (ph != (String*)0 && !isXmmHome(ph))
            {
            String* o = String.withCString("[");
            o.append(regView(ph, (u32)8));
            o.appendCString("]");
            return o;
            }
        loadZX(p, (u8)'a');
        return String.withCString("[rax]");
        }

    // The memory operand of a vector load or store: its folded address, or
    // the pointer loaded into rax.
    String* vecMemOp(IROperand* p)
        {
        if (p.kind() == (u8)OPK_USE && isFolded(p.val()))
            return foldedMemOp((IRInsn*)_fold.get((Hashable*)p.val()));
        String* ph = p.kind() == (u8)OPK_USE ? homeOf(p.val()) : (String*)0;
        if (ph != (String*)0 && !isXmmHome(ph))
            {
            // A homed pointer, as it is.
            String* o = String.withCString("[");
            o.append(regView(ph, (u32)8));
            o.appendCString("]");
            return o;
            }
        loadZX(p, (u8)'a');
        return String.withCString("[rax]");
        }

    void emitVStore(IRInsn* n)
        {
        if (n.ops().count() < (u32)2)
            return;
        IROperand* v = (IROperand*)n.ops().get((u32)1);
        if (v.kind() != (u8)OPK_USE)
            return;
        String* sv = vecOf(v.val());
        if (sv == (String*)0)
            return;
        bool flt = CgCommon.isFloatTy(laneOf(v.val().ty()));
        String* memop = vecMemOp((IROperand*)n.ops().get((u32)0));
        bool W = isYmm(sv);
        if (isZmm(sv))
            {
            _out.appendFormat("\t%s\tzmmword ptr %s, %s\n", flt ? "vmovups" : "vmovdqu32", memop.cString(), sv.cString());
            return;
            }
        _out.appendFormat("\t%s%s\t%s%s, %s\n", W ? "v" : "", flt ? "movups" : "movdqu",
                          W ? "ymmword ptr " : "", memop.cString(), sv.cString());
        }

    void emitVSplat(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        String* d = vecOf(n.res());
        if (d == (String*)0)
            return;
        String* lane = laneOf(n.res().ty());
        IROperand* src = (IROperand*)n.ops().get((u32)0);
        // 256- and 512-bit: the scalar into the register's low lane, then a
        // broadcast to the whole of it.
        if (isYmm(d) || isZmm(d))
            {
            String* x = lowHalf(d);
            // zmm16-31 have no xmm name the assemblers take: stage the scalar
            // in the emission scratch instead. As the reference.
            if (vregNum(d) >= (u32)16)
                x = String.withCString("xmm1");
            if (src.kind() == OPK_USE && isFolded(src.val()) && ((IRInsn*)_fold.get((Hashable*)src.val())).isOp(opLoad))
                {
                // The elided Load's memory operand: its own folded address, a
                // homed pointer, or the pointer in rax.
                IRInsn* ld = (IRInsn*)_fold.get((Hashable*)src.val());
                String* memop = loadMemOp(ld);
                bool f64 = lane != (String*)0 && IRType.is(lane, tyF64);
                bool f32 = lane != (String*)0 && IRType.is(lane, tyF32);
                bool q = lane != (String*)0 && irWidth(lane) == (u32)8;
                String* bc = String.withCString(f64 ? "vbroadcastsd" : (f32 ? "vbroadcastss" : (q ? "vpbroadcastq" : "vpbroadcastd")));
                _out.appendFormat("\t%s\t%s, %s ptr %s\n", bc.cString(), d.cString(), q ? "qword" : "dword", memop.cString());
                return;
                }
            // A scalar that lives in a stack slot is broadcast straight from
            // it: one `vpbroadcastd zmm, dword ptr [rbp-N]` where a load into
            // a GPR, a zeroing, a movd and a register broadcast were four,
            // and a dependency chain, in the hot loop (md5_mask's per-prefix
            // words, #30). Only a lane no wider than the value: its low
            // bytes are the lane's value.
            if (src.kind() == OPK_USE && src.val() != (IRValue*)0 && homeOf(src.val()) == (String*)0
                && hasSlot(src.val()))
                {
                bool f64 = lane != (String*)0 && IRType.is(lane, tyF64);
                bool f32 = lane != (String*)0 && IRType.is(lane, tyF32);
                u32 bw = lane == (String*)0 ? (u32)4 : irWidth(lane);
                if ((bw == (u32)4 || bw == (u32)8) && widthOfValue(src.val()) >= bw)
                    {
                    String* bc = String.withCString(f64 ? "vbroadcastsd" : (f32 ? "vbroadcastss"
                                                    : (bw == (u32)8 ? "vpbroadcastq" : "vpbroadcastd")));
                    _out.appendFormat("\t%s\t%s, %s ptr [rbp-%lu]\n", bc.cString(), d.cString(),
                                      bw == (u32)8 ? "qword" : "dword", slotOf(src.val()));
                    return;
                    }
                }
            if (lane != (String*)0 && IRType.is(lane, tyF64))
                {
                loadF(src, x);
                _out.appendFormat("\tvbroadcastsd\t%s, %s\n", d.cString(), x.cString());
                return;
                }
            if (lane != (String*)0 && IRType.is(lane, tyF32))
                {
                loadF(src, x);
                _out.appendFormat("\tvbroadcastss\t%s, %s\n", d.cString(), x.cString());
                return;
                }
            loadZX(src, (u8)'a');
            // Zero the register first (a VEX zeroing idiom, which the CPU
            // resolves at rename): a legacy-SSE movd keeps the upper 128 bits,
            // so on its own it waits for whatever last wrote the whole ymm
            // register, and in an unrolled loop that chains every iteration to
            // the one before (bug 613).
            _out.appendFormat("\tvpxor\t%s, %s, %s\n\tmovd\t%s, eax\n", x.cString(), x.cString(), x.cString(), x.cString());
            u32 bw = lane == (String*)0 ? (u32)4 : irWidth(lane);
            String* bc = String.withCString(bw == (u32)1 ? "vpbroadcastb" : (bw == (u32)2 ? "vpbroadcastw"
                                            : (bw == (u32)8 ? "vpbroadcastq" : "vpbroadcastd")));
            _out.appendFormat("\t%s\t%s, %s\n", bc.cString(), d.cString(), x.cString());
            return;
            }
        if (lane != (String*)0 && IRType.is(lane, tyF64))
            {
            loadF(src, d);
            _out.appendFormat("\tunpcklpd\t%s, %s\n", d.cString(), d.cString());
            return;
            }
        if (lane != (String*)0 && IRType.is(lane, tyF32))
            {
            loadF(src, d);
            _out.appendFormat("\tshufps\t%s, %s, 0\n", d.cString(), d.cString());
            return;
            }
        loadZX(src, (u8)'a');
        _out.appendFormat("\tmovd\t%s, eax\n", d.cString());
        u32 lw = lane == (String*)0 ? (u32)4 : irWidth(lane);
        if (lw == (u32)2)
            {
            // A dword pshufd would splat a 16-bit scalar as [c,0,c,0,…], zeroing
            // the odd lanes; the low WORD has to be broadcast first.
            _out.appendFormat("\tpshuflw\t%s, %s, 0\n\tpshufd\t%s, %s, 0\n",
                              d.cString(), d.cString(), d.cString(), d.cString());
            }
        else if (lw == (u32)1)
            {
            _out.appendFormat("\tpunpcklbw\t%s, %s\n\tpshuflw\t%s, %s, 0\n\tpshufd\t%s, %s, 0\n",
                              d.cString(), d.cString(), d.cString(), d.cString(),
                              d.cString(), d.cString());
            }
        else
            {
            _out.appendFormat("\tpshufd\t%s, %s, 0\n", d.cString(), d.cString());
            }
        }

    void emitVBin(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE)
            return;
        // A folded VLoad is the memory operand (computeVecLoadFolds); in
        // operand 0 only of a commutative op, so the two swap.
        IRInsn* vl = (IRInsn*)_vlFold.get((Hashable*)o1.val());
        if (vl == (IRInsn*)0)
            {
            vl = (IRInsn*)_vlFold.get((Hashable*)o0.val());
            if (vl != (IRInsn*)0)
                {
                IROperand* sw = o0;
                o0 = o1;
                o1 = sw;
                }
            }
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        String* b = vl != (IRInsn*)0 ? String.withCString("") : vecOf(o1.val());
        if (d == (String*)0 || a == (String*)0 || b == (String*)0)
            return;
        String* lane = laneOf(n.res().ty());
        String* mn = sseMnemFor(n.opc(), lane);
        if (vl != (IRInsn*)0 && mn != (String*)0 && (isYmm(d) || isZmm(d)))
            {
            String* memop = vecMemOp((IROperand*)vl.ops().get((u32)0));
            if (isZmm(d) && (mn.equals(String.withCString("pand")) || mn.equals(String.withCString("por")) || mn.equals(String.withCString("pxor"))))
                {
                String* m3 = String.withString(mn);
                m3.appendByte((u8)'d');
                mn = m3;
                }
            _out.appendFormat("\tv%s\t%s, %s, %s%s\n", mn.cString(), d.cString(), a.cString(),
                              isZmm(d) ? "zmmword ptr " : "ymmword ptr ", memop.cString());
            return;
            }
        if (mn == (String*)0)
            {
            unsupported(String.withCString("VBin:lane"));
            return;
            }
        bool flt = CgCommon.isFloatTy(lane);
        // 256-bit: the VEX three-operand form, which keeps both sources.
        if (isYmm(d))
            {
            _out.appendFormat("\tv%s\t%s, %s, %s\n", mn.cString(), d.cString(), a.cString(), b.cString());
            return;
            }
        // 512-bit: EVEX, the same three operands. The integer logic ops name
        // their element size there (vpandd), and have no other spelling.
        if (isZmm(d))
            {
            if (mn.equals(String.withCString("pand")) || mn.equals(String.withCString("por")) || mn.equals(String.withCString("pxor")))
                {
                String* m2 = String.withString(mn);
                m2.appendByte((u8)'d');
                mn = m2;
                }
            _out.appendFormat("\tv%s\t%s, %s, %s\n", mn.cString(), d.cString(), a.cString(), b.cString());
            return;
            }
        String* mov = String.withCString(flt ? "movaps" : "movdqa");
        // A float lane keeps its operands in order: with NaNs SSE returns the
        // destination's (add, mul) or the second source (max, min), so a swap
        // made the result depend on register allocation (#767). Integer
        // lanes commute exactly.
        bool commut = !n.isOp(opVSub) && !n.isOp(opVDiv) && !flt;
        // The two-address destructive form: compute in d, keeping whichever
        // source already sits there when the op allows it.
        if (d.equals(a))
            {
            _out.appendFormat("\t%s\t%s, %s\n", mn.cString(), d.cString(), b.cString());
            }
        else if (commut && d.equals(b))
            {
            _out.appendFormat("\t%s\t%s, %s\n", mn.cString(), d.cString(), a.cString());
            }
        else if (d.equals(b))
            {
            // d holds b, which the copy of a would overwrite: computed in the
            // xmm0 scratch instead.
            _out.appendFormat("\t%s\txmm0, %s\n", mov.cString(), a.cString());
            _out.appendFormat("\t%s\txmm0, %s\n", mn.cString(), b.cString());
            _out.appendFormat("\t%s\t%s, xmm0\n", mov.cString(), d.cString());
            }
        else
            {
            _out.appendFormat("\t%s\t%s, %s\n", mov.cString(), d.cString(), a.cString());
            _out.appendFormat("\t%s\t%s, %s\n", mn.cString(), d.cString(), b.cString());
            }
        }

    // Integer lanes need SSE2, and pmulld SSE4.1; float lanes plain SSE.
    static String* sseMnemFor(u16 op, String* lane)
        {
        bool flt = CgCommon.isFloatTy(lane);
        if (flt)
            {
            bool d = IRType.is(lane, tyF64);
            if (op == opVAdd)
                return String.withCString(d ? "addpd" : "addps");
            if (op == opVSub)
                return String.withCString(d ? "subpd" : "subps");
            if (op == opVMul)
                return String.withCString(d ? "mulpd" : "mulps");
            if (op == opVDiv)
                return String.withCString(d ? "divpd" : "divps");
            if (op == opVSqrt)
                return String.withCString(d ? "sqrtpd" : "sqrtps");
            if (op == opVAnd)
                return String.withCString(d ? "andpd" : "andps");
            if (op == opVOr)
                return String.withCString(d ? "orpd" : "orps");
            if (op == opVXor)
                return String.withCString(d ? "xorpd" : "xorps");
            if (op == opVMax)
                return String.withCString(d ? "maxpd" : "maxps");
            if (op == opVMin)
                return String.withCString(d ? "minpd" : "minps");
            return (String*)0;
            }
        u32 w = lane == (String*)0 ? (u32)4 : irWidth(lane);
        bool sgn = isSignedTy(lane);
        if (op == opVAdd)
            return String.withCString(w == (u32)1 ? "paddb" : (w == (u32)2 ? "paddw" : (w == (u32)4 ? "paddd" : "paddq")));
        if (op == opVSub)
            return String.withCString(w == (u32)1 ? "psubb" : (w == (u32)2 ? "psubw" : (w == (u32)4 ? "psubd" : "psubq")));
        if (op == opVMul)
            {
            // There is no byte-lane multiply.
            if (w == (u32)2)
                return String.withCString("pmullw");
            if (w == (u32)4)
                return String.withCString("pmulld");
            return (String*)0;
            }
        if (op == opVAnd)
            return String.withCString("pand");
        if (op == opVOr)
            return String.withCString("por");
        if (op == opVXor)
            return String.withCString("pxor");
        if (op == opVMax)
            {
            if (w == (u32)4)
                return String.withCString(sgn ? "pmaxsd" : "pmaxud");
            if (w == (u32)2)
                return String.withCString(sgn ? "pmaxsw" : "pmaxuw");
            if (w == (u32)1)
                return String.withCString(sgn ? "pmaxsb" : "pmaxub");
            return (String*)0;
            }
        if (op == opVMin)
            {
            if (w == (u32)4)
                return String.withCString(sgn ? "pminsd" : "pminud");
            if (w == (u32)2)
                return String.withCString(sgn ? "pminsw" : "pminuw");
            if (w == (u32)1)
                return String.withCString(sgn ? "pminsb" : "pminub");
            return (String*)0;
            }
        return (String*)0;
        }

    // The HIGH half of a 32x32 lane product. SSE2 gives only pmuludq, which
    // multiplies the EVEN lanes (0 and 2) into two 64-bit results, so the four
    // high halves take two products and a re-interleave:
    //
    //   r0 = a0*b0, a2*b2             (64-bit; the high halves are dwords 1, 3)
    //   r1 = a1*b1, a3*b3             (pshufd 0xF5 moves lanes 1 and 3 down)
    //   shufps 0xDD gathers the odd dwords <h0,h2,h1,h3>, pshufd 0xD8 orders them.
    //
    // Taking the odd dwords is what makes the two psrlq of the first form
    // unneeded, and a splat `b` (a constant divisor's magic number, every
    // lane the same) is its own odd-lane shuffle: 5 instructions where there
    // were 8 (int_muldiv, 2026-11-01). The operand order matters for
    // aliasing: `a` is dead once both products have read it, and `b` is read
    // into the DESTINATION last, so d may alias either input.
    void emitVMulHi(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        String* b = vecOf(o1.val());
        if (d == (String*)0 || a == (String*)0 || b == (String*)0)
            return;
        bool bSplat = _splatVec != (Map*)0 && _splatVec.get((Hashable*)Number.withU32(o1.val().pid())) != (Object*)0;
        if (isYmm(d) || isZmm(d))
            {
            // The same sequence in VEX.256 or EVEX.512: pmuludq / pshufd /
            // shufps all work within each 128-bit lane, which is exactly the
            // per-pair shape. Register 0 and 1 at the same width are scratch.
            String* w = d.substringBytes((u32)0, (u32)1);
            _out.appendFormat("\tvpmuludq\t%smm0, %s, %s\n", w.cString(), a.cString(), b.cString());
            _out.appendFormat("\tvpshufd\t%smm1, %s, 0xF5\n", w.cString(), a.cString());
            if (bSplat)
                _out.appendFormat("\tvpmuludq\t%smm1, %smm1, %s\n", w.cString(), w.cString(), b.cString());
            else
                {
                _out.appendFormat("\tvpshufd\t%s, %s, 0xF5\n", d.cString(), b.cString());
                _out.appendFormat("\tvpmuludq\t%smm1, %smm1, %s\n", w.cString(), w.cString(), d.cString());
                }
            // The merge. AVX2: the even products' high halves shifted down
            // to the even dwords, the odd ones already in the odd dwords,
            // and one immediate blend, no shuffle. AVX-512 has no immediate
            // dword blend, and a masked one measured little better than the
            // two shuffles; one two-table permute is what clang emits, and
            // was 11.7% faster on int_muldiv's loop on Zen 5 (107.4 ms ->
            // 94.9). Its lane order is a constant, loaded into d: both
            // products are in scratch by then, so d may alias a or b.
            if (isZmm(d))
                {
                _needMulHiIdx = true;
                _out.appendFormat("\tvmovdqu32\t%s, zmmword ptr [rip + __xc_vmulhi_idx]\n", d.cString());
                _out.appendFormat("\tvpermi2d\t%s, zmm0, zmm1\n", d.cString());
                return;
                }
            _out.appendCString("\tvpsrlq\tymm0, ymm0, 32\n");
            _out.appendFormat("\tvpblendd\t%s, ymm0, ymm1, 0xAA\n", d.cString());
            return;
            }
        _out.appendFormat("\tmovdqa\txmm0, %s\n", a.cString());
        _out.appendFormat("\tpmuludq\txmm0, %s\n", b.cString());
        _out.appendFormat("\tpshufd\txmm1, %s, 0xF5\n", a.cString());
        if (bSplat)
            _out.appendFormat("\tpmuludq\txmm1, %s\n", b.cString());
        else
            {
            _out.appendFormat("\tpshufd\t%s, %s, 0xF5\n", d.cString(), b.cString());
            _out.appendFormat("\tpmuludq\txmm1, %s\n", d.cString());
            }
        _out.appendFormat("\tmovdqa\t%s, xmm0\n", d.cString());
        _out.appendFormat("\tshufps\t%s, xmm1, 0xDD\n", d.cString());
        _out.appendFormat("\tpshufd\t%s, %s, 0xD8\n", d.cString(), d.cString());
        }

    // Lane-wise logical shift right by a CONSTANT. SSE2 spells this
    // psrlw/psrld/psrlq by lane width, all two-address and all taking the count
    // as an 8-bit immediate — there is no lane-wise variable shift below AVX2,
    // and the IR never asks for one.
    void emitVLShr(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        if (d == (String*)0 || a == (String*)0)
            return;
        String* lane = laneOf(n.res().ty());
        u32 lw = fieldWidth(lane);
        if (lw != (u32)2 && lw != (u32)4 && lw != (u32)8)
            return; // no byte-lane shift in SSE
        String* mn = String.withCString(lw == (u32)2 ? "psrlw" : (lw == (u32)8 ? "psrlq" : "psrld"));
        if (isYmm(d) || isZmm(d))
            {
            _out.appendFormat("\tv%s\t%s, %s, %d\n", mn.cString(), d.cString(), a.cString(),
                              ((IROperand*)n.ops().get((u32)1)).imm());
            return;
            }
        if (!d.equals(a))
            _out.appendFormat("\tmovdqa\t%s, %s\n", d.cString(), a.cString());
        _out.appendFormat("\t%s\t%s, %d\n", mn.cString(), d.cString(),
                          ((IROperand*)n.ops().get((u32)1)).imm());
        }

    // Lane-wise shift left by a constant: psllw/pslld/psllq by lane width,
    // as emitVLShr.
    void emitVShl(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        if (d == (String*)0 || a == (String*)0)
            return;
        String* lane = laneOf(n.res().ty());
        u32 lw = fieldWidth(lane);
        if (lw != (u32)2 && lw != (u32)4 && lw != (u32)8)
            return; // no byte-lane shift in SSE
        String* mn = String.withCString(lw == (u32)2 ? "psllw" : (lw == (u32)8 ? "psllq" : "pslld"));
        if (isYmm(d) || isZmm(d))
            {
            _out.appendFormat("\tv%s\t%s, %s, %d\n", mn.cString(), d.cString(), a.cString(),
                              ((IROperand*)n.ops().get((u32)1)).imm());
            return;
            }
        if (!d.equals(a))
            _out.appendFormat("\tmovdqa\t%s, %s\n", d.cString(), a.cString());
        _out.appendFormat("\t%s\t%s, %d\n", mn.cString(), d.cString(),
                          ((IROperand*)n.ops().get((u32)1)).imm());
        }

    // Lane-wise bitwise not: all ones in register 0 (emission scratch) at the
    // destination's width, xored in. EVEX has no all-ones compare into a
    // vector, so a 512-bit one comes from vpternlogd.
    void emitVNot(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        if (d == (String*)0 || a == (String*)0)
            return;
        if (isZmm(d))
            {
            _out.appendCString("\tvpternlogd\tzmm0, zmm0, zmm0, 0xFF\n");
            _out.appendFormat("\tvpxord\t%s, %s, zmm0\n", d.cString(), a.cString());
            return;
            }
        if (isYmm(d))
            {
            _out.appendCString("\tvpcmpeqd\tymm0, ymm0, ymm0\n");
            _out.appendFormat("\tvpxor\t%s, %s, ymm0\n", d.cString(), a.cString());
            return;
            }
        _out.appendCString("\tpcmpeqd\txmm0, xmm0\n");
        if (!d.equals(a))
            _out.appendFormat("\tmovdqa\t%s, %s\n", d.cString(), a.cString());
        _out.appendFormat("\tpxor\t%s, xmm0\n", d.cString());
        }

    // Lane-wise float square root, one source (`sqrtps d, a` / `vsqrtps d, a`).
    void emitVSqrt(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            { unsupported(n.op()); return; }
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE) { unsupported(n.op()); return; }
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        if (d == (String*)0 || a == (String*)0) { unsupported(n.op()); return; }
        String* lane = laneOf(n.res().ty());
        if (!CgCommon.isFloatTy(lane)) { unsupported(n.op()); return; }
        String* mn = sseMnemFor(n.opc(), lane);
        if (mn == (String*)0) { unsupported(n.op()); return; }
        if (isYmm(d) || isZmm(d))
            _out.appendFormat("\tv%s\t%s, %s\n", mn.cString(), d.cString(), a.cString());
        else
            _out.appendFormat("\t%s\t%s, %s\n", mn.cString(), d.cString(), a.cString());
        }

    void emitVReduceAdd(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* o = (IROperand*)n.ops().get((u32)0);
        if (o.kind() != (u8)OPK_USE)
            return;
        String* v = vecOf(o.val());
        if (v == (String*)0)
            return;
        // FLOAT lanes (an nbody-style reduction): fold to xmm with FP adds, then
        // a shuffle/square 4-lane add. The lanes are paired EXACTLY as arm64's
        // `faddp` does — (l0+l1)+(l2+l3) — so the two back ends round
        // identically; nbody counts bodies with a positive force and a handful
        // sit within rounding of zero, so a different pairing gave a different
        // checksum on one machine. Two scratch registers, because fdstFor may
        // place the destination in xmm0 itself.
        if (CgCommon.isFloatTy(n.res().ty()))
            {
            bool dq = IRType.is(n.res().ty(), tyF64);
            String* add = String.withCString(dq ? "addpd" : "addps");
            if (isZmm(v))
                {
                String* y = lowYmm(v);
                _out.appendFormat("\tvextractf64x4\tymm0, %s, 1\n\tv%s\t%s, %s, ymm0\n",
                                  v.cString(), add.cString(), y.cString(), y.cString());
                v = y;
                }
            if (isYmm(v))
                {
                String* x = lowHalf(v);
                _out.appendFormat("\tvextractf128\txmm0, %s, 1\n\tv%s\t%s, %s, xmm0\n",
                                  v.cString(), add.cString(), x.cString(), x.cString());
                v = x;
                }
            String* D = fdstFor(n.res(), (IROperand*)0, (IROperand*)0);
            if (dq)
                {
                _out.appendFormat("\tmovaps\txmm1, %s\n", v.cString());
                _out.appendFormat("\tshufpd\txmm1, xmm1, 0x1\n");
                _out.appendFormat("\t%s\txmm1, %s\n", add.cString(), v.cString());
                _out.appendFormat("\tmovaps\t%s, xmm1\n", D.cString());
                }
            else
                {
                _out.appendFormat("\tmovaps\txmm1, %s\n", v.cString());
                _out.appendFormat("\tshufps\txmm1, xmm1, 0xB1\n");
                _out.appendFormat("\t%s\txmm1, %s\n", add.cString(), v.cString());
                _out.appendFormat("\tmovaps\txmm0, xmm1\n");
                _out.appendFormat("\tshufps\txmm0, xmm0, 0x4E\n");
                _out.appendFormat("\t%s\txmm0, xmm1\n", add.cString());
                _out.appendFormat("\tmovaps\t%s, xmm0\n", D.cString());
                }
            storeF(D, n.res());
            return;
            }
        // From a ymm or zmm the function is AVX code with the upper halves
        // live, and a legacy-SSE phaddd there merges with them: on a Zen 3 the
        // AVX2 escape loop, which reduces its lane mask every iteration, ran
        // 10x slower than its SSE build. So the VEX fold, shuffles and adds.
        bool vex = isZmm(v) || isYmm(v);
        if (isZmm(v))
            {
            // Fold the high 256 bits onto the low, then the 256-bit fold below.
            String* y = lowYmm(v);
            _out.appendFormat("\tvextracti64x4\tymm0, %s, 1\n\tvpaddd\t%s, %s, ymm0\n",
                              v.cString(), y.cString(), y.cString());
            v = y;
            }
        if (isYmm(v))
            {
            // Fold the high 128 bits onto the low, then the 4-lane fold below.
            String* x = lowHalf(v);
            _out.appendFormat("\tvextracti128\txmm0, %s, 1\n\tvpaddd\t%s, %s, xmm0\n",
                              v.cString(), x.cString(), x.cString());
            v = x;
            }
        if (vex)
            {
            _out.appendFormat("\tvpshufd\txmm0, %s, 0x4E\n\tvpaddd\t%s, %s, xmm0\n", v.cString(), v.cString(), v.cString());
            _out.appendFormat("\tvpshufd\txmm0, %s, 0xB1\n\tvpaddd\t%s, %s, xmm0\n", v.cString(), v.cString(), v.cString());
            }
        else
            _out.appendFormat("\tphaddd\t%s, %s\n\tphaddd\t%s, %s\n",
                              v.cString(), v.cString(), v.cString(), v.cString());
        _out.appendFormat("\tmovd\teax, %s\n", v.cString());
        store((u8)'a', n.res());
        }

    // The four lanes fold pairwise through two shuffles; xmm0 is free scratch.
    void emitVReduceMinMax(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* o = (IROperand*)n.ops().get((u32)0);
        if (o.kind() != (u8)OPK_USE)
            return;
        String* v = vecOf(o.val());
        if (v == (String*)0)
            return;
        bool sgn = isSignedTy(n.res().ty());
        String* mn = n.isOp(opVReduceMax)
                         ? String.withCString(sgn ? "pmaxsd" : "pmaxud")
                         : String.withCString(sgn ? "pminsd" : "pminud");
        // VEX throughout from a ymm or zmm, as the sum's fold above.
        bool vex = isZmm(v) || isYmm(v);
        if (isZmm(v))
            {
            String* y = lowYmm(v);
            _out.appendFormat("\tvextracti64x4\tymm0, %s, 1\n\tv%s\t%s, %s, ymm0\n",
                              v.cString(), mn.cString(), y.cString(), y.cString());
            v = y;
            }
        if (isYmm(v))
            {
            String* x = lowHalf(v);
            _out.appendFormat("\tvextracti128\txmm0, %s, 1\n\tv%s\t%s, %s, xmm0\n",
                              v.cString(), mn.cString(), x.cString(), x.cString());
            v = x;
            }
        if (vex)
            {
            _out.appendFormat("\tvpshufd\txmm0, %s, 0x4E\n\tv%s\t%s, %s, xmm0\n",
                              v.cString(), mn.cString(), v.cString(), v.cString());
            _out.appendFormat("\tvpshufd\txmm0, %s, 0xB1\n\tv%s\t%s, %s, xmm0\n",
                              v.cString(), mn.cString(), v.cString(), v.cString());
            }
        else
            {
            _out.appendFormat("\tpshufd\txmm0, %s, 0x4E\n\t%s\t%s, xmm0\n",
                              v.cString(), mn.cString(), v.cString());
            _out.appendFormat("\tpshufd\txmm0, %s, 0xB1\n\t%s\t%s, xmm0\n",
                              v.cString(), mn.cString(), v.cString());
            }
        _out.appendFormat("\tmovd\teax, %s\n", v.cString());
        store((u8)'a', n.res());
        }

    // VRotl d, a, #c: a lane rotate left (32-bit lanes). vprold at 64 bytes;
    // the shifts and an or below that (ymm0/ymm1, xmm0/xmm1 the scratch).
    void emitVRotl(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_IMMI)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        if (d == (String*)0 || a == (String*)0 || fieldWidth(laneOf(n.res().ty())) != (u32)4)
            return;
        i64 c = o1.imm();
        if (isZmm(d))
            _out.appendFormat("\tvprold\t%s, %s, %lld\n", d.cString(), a.cString(), c);
        else if (isYmm(d))
            _out.appendFormat("\tvpslld\tymm0, %s, %lld\n\tvpsrld\tymm1, %s, %lld\n\tvpor\t%s, ymm0, ymm1\n",
                              a.cString(), c, a.cString(), (i64)32 - c, d.cString());
        else
            _out.appendFormat("\tmovdqa\txmm0, %s\n\tpslld\txmm0, %lld\n\tmovdqa\txmm1, %s\n\tpsrld\txmm1, %lld\n\tpor\txmm0, xmm1\n\tmovdqa\t%s, xmm0\n",
                              a.cString(), c, a.cString(), (i64)32 - c, d.cString());
        }

    // VBsl d, m, a, b: a where m is set, else b. At 64 bytes one vpternlogd,
    // its immediate chosen by which operand d already is (it is overwritten):
    // 0xCA with the mask first, 0xE2 with a, 0xB8 with b. Below that, and/andn/or.
    void emitVBsl(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)3)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        IROperand* o2 = (IROperand*)n.ops().get((u32)2);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE || o2.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* m = vecOf(o0.val());
        String* a = vecOf(o1.val());
        String* b = vecOf(o2.val());
        if (d == (String*)0 || m == (String*)0 || a == (String*)0 || b == (String*)0)
            return;
        if (isZmm(d))
            {
            if (d.equals(m))
                _out.appendFormat("\tvpternlogd\t%s, %s, %s, 202\n", d.cString(), a.cString(), b.cString());
            else if (d.equals(a))
                _out.appendFormat("\tvpternlogd\t%s, %s, %s, 226\n", d.cString(), m.cString(), b.cString());
            else if (d.equals(b))
                _out.appendFormat("\tvpternlogd\t%s, %s, %s, 184\n", d.cString(), m.cString(), a.cString());
            else
                _out.appendFormat("\tvmovdqa64\t%s, %s\n\tvpternlogd\t%s, %s, %s, 202\n", d.cString(), m.cString(),
                                  d.cString(), a.cString(), b.cString());
            return;
            }
        if (isYmm(d))
            {
            _out.appendFormat("\tvpandn\tymm0, %s, %s\n\tvpand\tymm1, %s, %s\n\tvpor\t%s, ymm0, ymm1\n",
                              m.cString(), b.cString(), m.cString(), a.cString(), d.cString());
            return;
            }
        _out.appendFormat("\tmovdqa\txmm0, %s\n\tpandn\txmm0, %s\n\tmovdqa\txmm1, %s\n\tpand\txmm1, %s\n\tpor\txmm0, xmm1\n\tmovdqa\t%s, xmm0\n",
                          m.cString(), b.cString(), m.cString(), a.cString(), d.cString());
        }

    // A lane-wise float compare, to the 0/-1 mask VICmp gives: cmpps's
    // predicate immediate (0 eq, 1 lt, 2 le, 4 neq-unordered), with `>` and
    // `>=` as `<` and `<=` swapped round, since SSE has no ordered gt/ge. At
    // 64 bytes the compare writes an opmask and vpmovm2d widens it back.
    void emitVFCmp(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        String* b = vecOf(o1.val());
        String* p = n.pred();
        if (d == (String*)0 || a == (String*)0 || b == (String*)0 || p == (String*)0)
            return;
        u32 pr = (u32)0;
        bool swap = false;
        if (p.equals(String.withCString("OEQ")))
            pr = (u32)0;
        else if (p.equals(String.withCString("OLT")))
            pr = (u32)1;
        else if (p.equals(String.withCString("OLE")))
            pr = (u32)2;
        else if (p.equals(String.withCString("UNE")))
            pr = (u32)4;
        else if (p.equals(String.withCString("OGT")))
            {
            pr = (u32)1;
            swap = true;
            }
        else if (p.equals(String.withCString("OGE")))
            {
            pr = (u32)2;
            swap = true;
            }
        else
            {
            // No vcmpps predicate is wired for it (ONE needs an ordered test
            // as well). It emitted nothing, leaving the mask unwritten.
            String* what = String.withCString("VFCmp predicate ");
            what.append(p);
            unsupported(what);
            return;
            }
        String* lhs = swap ? b : a;
        String* rhs = swap ? a : b;
        if (isZmm(d))
            {
            _out.appendFormat("\tvcmpps\tk1, %s, %s, %u\n\tvpmovm2d\t%s, k1\n",
                              lhs.cString(), rhs.cString(), pr, d.cString());
            return;
            }
        if (isYmm(d))
            {
            _out.appendFormat("\tvcmpps\t%s, %s, %s, %u\n", d.cString(), lhs.cString(), rhs.cString(), pr);
            return;
            }
        if (d.equals(lhs))
            _out.appendFormat("\tcmpps\t%s, %s, %u\n", d.cString(), rhs.cString(), pr);
        else if (d.equals(rhs))
            _out.appendFormat("\tmovdqa\txmm0, %s\n\tcmpps\txmm0, %s, %u\n\tmovdqa\t%s, xmm0\n",
                              lhs.cString(), rhs.cString(), pr, d.cString());
        else
            _out.appendFormat("\tmovdqa\t%s, %s\n\tcmpps\t%s, %s, %u\n",
                              d.cString(), lhs.cString(), d.cString(), rhs.cString(), pr);
        }

    // The 16-bit floats' lanes (float sizes P1): eight halves in an xmm
    // beside the eight 32-bit lanes in a ymm (the vectoriser makes them in
    // 32-byte code only). F16C converts; vpmovzxwd widens; a narrow is
    // vpackusdw of the two halves of the ymm (each lane is below 2^16, so the
    // saturation never acts). xmm0 is the emission scratch. As the reference.
    void emitVHalfConv(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        if (d == (String*)0 || a == (String*)0)
            return;
        if (n.isOp(opVFpExt))
            _out.appendFormat("\tvcvtph2ps\t%s, %s\n", d.cString(), a.cString());
        else if (n.isOp(opVFpTrunc))
            _out.appendFormat("\tvcvtps2ph\t%s, %s, 0\n", d.cString(), a.cString());
        else if (n.isOp(opVWiden))
            {
            _out.appendFormat("\tvpmovzxwd\t%s, %s\n", d.cString(), a.cString());
            i64 sh = n.ops().count() > (u32)1 ? ((IROperand*)n.ops().get((u32)1)).imm() : (i64)0;
            if (sh != (i64)0)
                _out.appendFormat("\tvpslld\t%s, %s, %lld\n", d.cString(), d.cString(), sh);
            }
        else
            {
            String* ax = String.withCString("x");
            ax.append(a.substringBytes((u32)1, a.byteLength() - (u32)1));
            _out.appendFormat("\tvextracti128\txmm0, %s, 1\n\tvpackusdw\t%s, %s, xmm0\n",
                              a.cString(), d.cString(), ax.cString());
            }
        }

    // Signed 32-bit lanes to float ones.
    void emitVSIToFp(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        if (d == (String*)0 || a == (String*)0)
            return;
        if (isYmm(d) || isZmm(d))
            _out.appendFormat("\tvcvtdq2ps\t%s, %s\n", d.cString(), a.cString());
        else
            _out.appendFormat("\tcvtdq2ps\t%s, %s\n", d.cString(), a.cString());
        }

    // Float lanes to signed 32-bit ones, truncating (#27): 2^31 out of range,
    // which the vectoriser masks where xc gives 0.
    void emitVFpToSI(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        if (o0.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        if (d == (String*)0 || a == (String*)0)
            return;
        if (isYmm(d) || isZmm(d))
            _out.appendFormat("\tvcvttps2dq\t%s, %s\n", d.cString(), a.cString());
        else
            _out.appendFormat("\tcvttps2dq\t%s, %s\n", d.cString(), a.cString());
        }

    void emitVICmp(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        if (o0.kind() != (u8)OPK_USE || o1.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o0.val());
        String* b = vecOf(o1.val());
        if (d == (String*)0 || a == (String*)0 || b == (String*)0)
            return;
        String* p = n.pred();
        bool useEq = false;
        bool swap = false;
        bool invert = false;
        bool uns = false;
        if (p == (String*)0)
            return;
        if (p.equals(String.withCString("SGT")))
            {
            }
        else if (p.equals(String.withCString("SLT")))
            {
            swap = true;
            }
        else if (p.equals(String.withCString("SGE")))
            {
            swap = true;
            invert = true;
            }
        else if (p.equals(String.withCString("SLE")))
            {
            invert = true;
            }
        else if (p.equals(String.withCString("UGT")))
            {
            uns = true;
            }
        else if (p.equals(String.withCString("ULT")))
            {
            uns = true;
            swap = true;
            }
        else if (p.equals(String.withCString("UGE")))
            {
            uns = true;
            swap = true;
            invert = true;
            }
        else if (p.equals(String.withCString("ULE")))
            {
            uns = true;
            invert = true;
            }
        else if (p.equals(String.withCString("EQ")))
            {
            useEq = true;
            }
        else if (p.equals(String.withCString("NE")))
            {
            useEq = true;
            invert = true;
            }
        else
            return;
        String* lhs = swap ? b : a;
        String* rhs = swap ? a : b;
        // The compare must be taken at the LANE width. Every mnemonic here used
        // to be the `d` (32-bit) form whatever the lanes were, so a vector of
        // BYTES was compared four at a time as one dword and a match needed all
        // four to coincide: `if (buf[i] == 44) n++` counted 0 instead of 64,
        // silently, in string_scan (bug 223).
        u32 lw = fieldWidth(laneOf(n.res().ty()));
        if (lw != (u32)1 && lw != (u32)2 && lw != (u32)4)
            return;         // 64-bit lanes need SSE4.2 pcmpgtq; not emitted today
        String* sfx = String.withCString(lw == (u32)1 ? "b" : (lw == (u32)2 ? "w" : "d"));
        if (isZmm(d))
            {
            // EVEX compares take the predicate and the signedness directly and
            // write an opmask; vpmovm2* turns it back into the 0/-1 lanes the
            // rest of the code expects. Predicates: 0 eq, 1 lt, 2 le, 4 ne,
            // 5 nlt (ge), 6 nle (gt).
            u32 pr = (u32)0;
            bool un = p.hasPrefix(String.withCString("U"));
            if (p.equals(String.withCString("NE")))
                pr = (u32)4;
            else if (p.hasSuffix(String.withCString("LT")))
                pr = (u32)1;
            else if (p.hasSuffix(String.withCString("LE")))
                pr = (u32)2;
            else if (p.hasSuffix(String.withCString("GE")))
                pr = (u32)5;
            else if (p.hasSuffix(String.withCString("GT")))
                pr = (u32)6;
            _out.appendFormat("\tvpcmp%s%s\tk1, %s, %s, %u\n\tvpmovm2%s\t%s, k1\n",
                              un ? "u" : "", sfx.cString(), a.cString(), b.cString(), pr,
                              sfx.cString(), d.cString());
            return;
            }
        if (isYmm(d))
            {
            // VEX.256: three-operand, so no copies; ymm0/ymm1 are the scratch.
            if (uns && !useEq)
                {
                if (lw == (u32)1)
                    _out.appendCString("\tvpcmpeqd\tymm1, ymm1, ymm1\n\tvpabsb\tymm1, ymm1\n\tvpsllw\tymm1, ymm1, 7\n");
                else if (lw == (u32)2)
                    _out.appendCString("\tvpcmpeqd\tymm1, ymm1, ymm1\n\tvpsllw\tymm1, ymm1, 15\n");
                else
                    _out.appendCString("\tvpcmpeqd\tymm1, ymm1, ymm1\n\tvpslld\tymm1, ymm1, 31\n");
                _out.appendFormat("\tvpxor\tymm0, %s, ymm1\n\tvpxor\tymm1, %s, ymm1\n",
                                  rhs.cString(), lhs.cString());
                _out.appendFormat("\tvpcmpgt%s\t%s, ymm1, ymm0\n", sfx.cString(), d.cString());
                }
            else
                _out.appendFormat("\tv%s%s\t%s, %s, %s\n", useEq ? "pcmpeq" : "pcmpgt", sfx.cString(),
                                  d.cString(), lhs.cString(), rhs.cString());
            if (invert)
                _out.appendFormat("\tvpcmpeqd\tymm0, ymm0, ymm0\n\tvpxor\t%s, %s, ymm0\n",
                                  d.cString(), d.cString());
            return;
            }
        if (uns && !useEq)
            {
            // There is no unsigned packed compare, so both sides are biased by
            // the lane's sign bit — flipping it turns unsigned order into
            // signed order. All-ones shifted into place gives the mask; for
            // BYTES that needs 0x01 per byte first (pabsb of all-ones),
            // because shifting all-ones left by 7 in 16-bit units leaves
            // 0xFF80, not 0x8080.
            if (lw == (u32)1)
                _out.appendCString("\tpcmpeqd\txmm1, xmm1\n\tpabsb\txmm1, xmm1\n\tpsllw\txmm1, 7\n");
            else if (lw == (u32)2)
                _out.appendCString("\tpcmpeqd\txmm1, xmm1\n\tpsllw\txmm1, 15\n");
            else
                _out.appendCString("\tpcmpeqd\txmm1, xmm1\n\tpslld\txmm1, 31\n");
            // The result may share rhs's register (a swapped predicate puts
            // the vector there), so rhs is read first when it does.
            if (d.equals(rhs) && !d.equals(lhs))
                {
                _out.appendFormat("\tmovdqa\txmm0, %s\n\tpxor\txmm0, xmm1\n", rhs.cString());
                _out.appendFormat("\tmovdqa\t%s, %s\n\tpxor\t%s, xmm1\n",
                                  d.cString(), lhs.cString(), d.cString());
                }
            else
                {
                _out.appendFormat("\tmovdqa\t%s, %s\n\tpxor\t%s, xmm1\n",
                                  d.cString(), lhs.cString(), d.cString());
                _out.appendFormat("\tmovdqa\txmm0, %s\n\tpxor\txmm0, xmm1\n", rhs.cString());
                }
            _out.appendFormat("\tpcmpgt%s\t%s, xmm0\n", sfx.cString(), d.cString());
            }
        else
            {
            String* cmp = String.withCString(useEq ? "pcmpeq" : "pcmpgt");
            cmp.append(sfx);
            if (d.equals(lhs))
                {
                _out.appendFormat("\t%s\t%s, %s\n", cmp.cString(), d.cString(), rhs.cString());
                }
            else if (useEq && d.equals(rhs))
                {
                _out.appendFormat("\t%s\t%s, %s\n", cmp.cString(), d.cString(), lhs.cString());
                }
            else if (d.equals(rhs))
                {
                // pcmpgt is not symmetric: rhs, in the result's register,
                // goes to xmm0 before lhs is copied over it.
                _out.appendFormat("\tmovdqa\txmm0, %s\n\tmovdqa\t%s, %s\n", rhs.cString(), d.cString(), lhs.cString());
                _out.appendFormat("\t%s\t%s, xmm0\n", cmp.cString(), d.cString());
                }
            else
                {
                _out.appendFormat("\tmovdqa\t%s, %s\n", d.cString(), lhs.cString());
                _out.appendFormat("\t%s\t%s, %s\n", cmp.cString(), d.cString(), rhs.cString());
                }
            }
        if (invert)
            _out.appendFormat("\tpcmpeqd\txmm0, xmm0\n\tpxor\t%s, xmm0\n", d.cString());
        }

    // A widening pairwise add: u8 pairs to u16 via pmaddubsw against all-ones
    // bytes (it multiplies unsigned bytes), and u16 pairs to u32 as each
    // dword's high half shifted down plus its low half. pmaddwd multiplies
    // signed words, so a u16 of 0x8000 or more would add as negative.
    void emitVAddLP(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* o = (IROperand*)n.ops().get((u32)0);
        if (o.kind() != (u8)OPK_USE)
            return;
        String* d = vecOf(n.res());
        String* a = vecOf(o.val());
        if (d == (String*)0 || a == (String*)0)
            return;
        String* inLane = laneOf(o.val().ty());
        u32 iw = inLane == (String*)0 ? (u32)2 : fieldWidth(inLane);
        // u16 lanes that are themselves sums of u8 pairs are at most 510, so
        // pmaddwd's signed multiply adds them exactly, in one instruction.
        bool exact = iw != (u32)1 && !sumOfBytePairs(o.val());
        // 256 and 512 bits (bug 644): the VEX/EVEX three-operand forms (the
        // reference explains).
        if (exact && (d.hasPrefix(String.withCString("ymm")) || d.hasPrefix(String.withCString("zmm"))))
            {
            string k = d.hasPrefix(String.withCString("zmm")) ? "zmm0" : "ymm0";
            _out.appendFormat("\tvpsrld\t%s, %s, 16\n\tvpslld\t%s, %s, 16\n\tvpsrld\t%s, %s, 16\n\tvpaddd\t%s, %s, %s\n",
                              k, a.cString(), d.cString(), a.cString(), d.cString(), d.cString(), d.cString(), d.cString(), k);
            return;
            }
        if (d.hasPrefix(String.withCString("ymm")) || d.hasPrefix(String.withCString("zmm")))
            {
            bool z = d.hasPrefix(String.withCString("zmm"));
            string k = z ? "zmm0" : "ymm0";
            // All-ones for a zmm: zero zmm0 first so vpternlogd does not wait
            // on its last value (the reference explains).
            if (z)
                _out.appendCString("\tvpxord\tzmm0, zmm0, zmm0\n\tvpternlogd\tzmm0, zmm0, zmm0, 0xff\n");
            else
                _out.appendCString("\tvpcmpeqd\tymm0, ymm0, ymm0\n");
            if (iw == (u32)1)
                _out.appendFormat("\tvpabsb\t%s, %s\n", k, k);
            else
                _out.appendFormat("\tvpsrlw\t%s, %s, 15\n", k, k);
            if (iw == (u32)1)
                _out.appendFormat("\tvpmaddubsw\t%s, %s, %s\n", d.cString(), a.cString(), k);
            else
                _out.appendFormat("\tvpmaddwd\t%s, %s, %s\n", d.cString(), a.cString(), k);
            return;
            }
        if (exact)
            _out.appendFormat("\tmovdqa\txmm0, %s\n\tpsrld\txmm0, 16\n", a.cString());
        if (!d.equals(a))
            _out.appendFormat("\tmovdqa\t%s, %s\n", d.cString(), a.cString());
        if (iw == (u32)1)
            {
            _out.appendCString("\tpcmpeqd\txmm0, xmm0\n\tpabsb\txmm0, xmm0\n");
            _out.appendFormat("\tpmaddubsw\t%s, xmm0\n", d.cString());
            }
        else if (exact)
            _out.appendFormat("\tpslld\t%s, 16\n\tpsrld\t%s, 16\n\tpaddd\t%s, xmm0\n", d.cString(), d.cString(), d.cString());
        else
            {
            _out.appendCString("\tpcmpeqd\txmm0, xmm0\n\tpsrlw\txmm0, 15\n");
            _out.appendFormat("\tpmaddwd\t%s, xmm0\n", d.cString());
            }
        }

    // Whether a u16 vector is a widening pairwise add of u8 lanes: each lane
    // then holds at most 2 x 255, below pmaddwd's signed range.
    bool sumOfBytePairs(IRValue* v)
        {
        IRInsn* w = defInsnFor(v);
        if (w == (IRInsn*)0 || w.opc() != (u16)opVAddLP || w.ops().count() < (u32)1)
            return false;
        IROperand* wo = (IROperand*)w.ops().get((u32)0);
        if (wo.kind() != (u8)OPK_USE)
            return false;
        String* l = laneOf(wo.val().ty());
        return l != (String*)0 && fieldWidth(l) == (u32)1;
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

    // Linear scan over xmm8-xmm15, with a vector phi's incoming values coalesced
    // onto the phi's own class so a reduction accumulator updates in place.
    void assignVectorRegs(IRFunc* fn)
        {
        _vec = new Map();
        _vRemat = new Map();
        _vSpill = new Map();
        _vSpillAlias = new Map();
        _vPhiSpillable = new Map();
        _vecClass = new Map();
        if (_hasAsm)
            return;
        Array* vecVals = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            collectVecs(vecVals, bb.phis());
            collectVecs(vecVals, bb.insns());
            }
        // A VLoad folded into its reader has no register.
        if (_vlFold.count() > (u32)0)
            {
            Array* kept = new Array();
            for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1)
                if (_vlFold.get((Hashable*)vecVals.get(i)) == (Object*)0)
                    kept.add(vecVals.get(i));
            vecVals = kept;
            }
        if (vecVals.count() == (u32)0)
            return;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* p = (IRInsn*)bb.phis().get(i);
                if (p.res() == (IRValue*)0 || !isVecTy(p.res().ty()))
                    continue;
                for (u32 k = (u32)0; k < p.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)p.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && !vecPhiInLive(fn, p, b, o.val()))
                        _vecClass.set((Hashable*)o.val(), (Object*)p.res());
                    }
                }
            }
        Array* classes = new Array();
        Map* lo = new Map();
        Map* hi = new Map();
        Array* blkStart = new Array();
        Array* blkEnd = new Array();
        Map* blkIdx = new Map();   // block -> index, for the back-edge test below (#331)
        i32 pos = (i32)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            blkIdx.set((Hashable*)bb, (Object*)Number.with(b));
            blkStart.add((Object*)Number.withI32(pos));
            pos = touchList(bb.phis(), vecVals, classes, lo, hi, pos);
            pos = touchList(bb.insns(), vecVals, classes, lo, hi, pos);
            if (bb.term() != (IRInsn*)0)
                pos = touchInsn(bb.term(), vecVals, classes, lo, hi, pos);
            blkEnd.add((Object*)Number.withI32(pos > (i32)0 ? pos - (i32)1 : (i32)0));
            }
        // A loop-invariant vector materialised before the loop is read on every
        // iteration, but the plain [min, max] scan ends it at its last TEXTUAL
        // use — after which a later in-loop op takes its register and corrupts
        // it. Extending across the back edge only ever lengthens an interval.
        for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1)
            {
            IRInsn* t = ((IRBlock*)fn.blocks().get(bi)).term();
            if (t == (IRInsn*)0)
                continue;
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0)
                    continue;
                Object* ti = blkIdx.get((Hashable*)o.blk());
                i32 tgt = ti == (Object*)0 ? (i32)-1 : (i32)((Number*)ti).asU32();
                if (tgt < (i32)0 || (u32)tgt > bi)
                    continue;
                i32 loopStart = ((Number*)blkStart.get((u32)tgt)).asI32();
                i32 loopEnd = ((Number*)blkEnd.get(bi)).asI32();
                for (u32 c = (u32)0; c < classes.count(); c = c + (u32)1)
                    {
                    IRValue* cls = (IRValue*)classes.get(c);
                    i32 l = ((Number*)lo.get((Hashable*)cls)).asI32();
                    i32 h = ((Number*)hi.get((Hashable*)cls)).asI32();
                    if (l < loopStart && h >= loopStart && h <= loopEnd)
                        hi.set((Hashable*)cls, (Object*)Number.withI32(loopEnd));
                    }
                }
            }
        sortByStart(classes, lo);
        // Pool: xmm2..xmm15 (xmm0/xmm1 stay emission scratch). Allocation pops
        // from the END, so the order is reverse preference: xmm15..xmm8 first
        // (the historical pool), then xmm5..xmm2, and xmm7/xmm6 dead last —
        // those two are callee-saved on Win64 (the prologue does not save xmm
        // regs), so they are touched only under pressure no real program has
        // reached (#1198).
        // Which instruction defines each class, and which classes are phi
        // results — for the two-address coalescing below.
        Map* defOfCls = new Map();
        Array* phiCls = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ph = (IRInsn*)bb.phis().get(i);
                if (ph.res() != (IRValue*)0 && isVecTy(ph.res().ty()))
                    phiCls.add((Object*)classOfVec(ph.res()));
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() != (IRValue*)0 && isVecTy(n.res().ty()))
                    defOfCls.set((Hashable*)classOfVec(n.res()), (Object*)n);
                }
            }

        // The classes whose every value is a 64-byte vector, which alone may
        // take zmm16-31; none at all outside an AVX-512 function. A reduction
        // folds its source in place through the register's ymm and xmm names
        // (VReduce*), so a class it reads keeps a register those can name. As
        // the reference.
        Map* zmmOnly = new Map();
        Map* notZmm = new Map();
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)vecVals.get(i);
            if (isWide512VecTy(v.ty()))
                zmmOnly.set((Hashable*)classOfVec(v), (Object*)v);
            else
                notZmm.set((Hashable*)classOfVec(v), (Object*)v);
            }
        Array* nz = notZmm.allKeys();
        for (u32 i = (u32)0; i < nz.count(); i = i + (u32)1)
            zmmOnly.remove((Hashable*)nz.get(i));
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if ((n.isOp(opVReduceAdd) || n.isOp(opVReduceMax)
                     || n.isOp(opVReduceMin))
                    && n.ops().count() > (u32)0 && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_USE)
                    zmmOnly.remove((Hashable*)classOfVec(((IROperand*)n.ops().get((u32)0)).val()));
                }
            }
        _vZmmOnly = zmmOnly;
        _vRemat = new Map();
        Map* regOf = vecScanX(fn, classes, lo, hi, defOfCls, phiCls, false);
        if (regOf == (Map*)0)
            {
            // Out of registers: again with xmm12-xmm15 held back as scratch,
            // and whenever the pool is empty the class that ends last given up:
            // a constant splat made again at each read, anything else spilled
            // to its frame slot (no phi class: its edges copy registers).
            _vRemat = new Map();
            _vSpill = new Map();
            _vSpillAlias = new Map();
            _vSpillable = new Map();
            _vRematOf = vecRematCandidates(fn, vecVals, phiCls);
            regOf = vecScanX(fn, classes, lo, hi, defOfCls, phiCls, true);
            }
        if (regOf == (Map*)0)
            {
            // Still out: again with the phi classes whose edges copy nothing
            // among the candidates (#307), so a function that fitted before is
            // allocated as before. As the reference.
            _vRemat = new Map();
            _vSpill = new Map();
            _vSpillAlias = new Map();
            _vSpillable = new Map();
            _vRematOf = vecRematCandidates(fn, vecVals, phiCls);
            _vPhiSpillable = vecPhiSpillCandidates(fn);
            regOf = vecScanX(fn, classes, lo, hi, defOfCls, phiCls, true);
            }
        if (regOf == (Map*)0)
            {
            Stdio.printf("xcc-cg-x86_64: error: vector register pressure "
                         "exceeded the 14-register SSE pool in '%s'\n",
                         fn.name().cString());
            Process.exit((i32)1);
            }
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)vecVals.get(i);
            Object* r = regOf.get((Hashable*)classOfVec(v));
            if (r == (Object*)0)
                continue;
            // A 32-byte vector (-mavx2) lives in the same register
            // under its 256-bit name; every emitter keys its VEX form off "ymm".
            // A 64-byte vector (-mavx512) is the same register again as zmm.
            String* name = String.withCString(isWide512VecTy(v.ty()) ? "zmm" : (isWideVecTy(v.ty()) ? "ymm" : "xmm"));
            name.appendFormat("%lu", ((Number*)r).asU32());
            _vec.set((Hashable*)v, (Object*)name);
            }
        }

    Map* _vRemat;       // value -> the constant its splat broadcasts (no register)
    Map* _vRematOf;     // the classes that are a constant's splat
    Map* _vSpill;       // values that live in their frame slot, no register
    Map* _vSpillable;   // the classes that may be given up: one member, no phi
    Map* _vPhiSpillable; // the phi classes that may live in a slot (phi -> phi)
    // A spilled phi class's other members (the values coalesced onto the
    // phi): member -> the phi, whose slot they share as they would share its
    // register.
    Map* _vSpillAlias;
    Map* _vZmmOnly;     // the classes that may take zmm16-31 (every value 64 bytes)

    // The scan: class -> register, or 0 when the pool runs out. With `remat`,
    // xmm13-xmm15 stay out of the pool and a constant splat gives way.
    Map* vecScanX(IRFunc* fn, Array* classes, Map* lo, Map* hi, Map* defOfCls, Array* phiCls, bool remat)
        {
        Array* freePool = new Array();
        freePool.add((Object*)Number.withU32((u32)6));
        freePool.add((Object*)Number.withU32((u32)7));
        for (u32 r = (u32)2; r <= (u32)5; r = r + (u32)1)
            freePool.add((Object*)Number.withU32(r));
        for (u32 r = (u32)8; r <= (remat ? (u32)11 : (u32)15); r = r + (u32)1)
            freePool.add((Object*)Number.withU32(r));
        // zmm16-31 (AVX-512): only for a class whose every value is 64 bytes,
        // so a register past 15 is never named as xmm/ymm. Taken first; a
        // freed one goes back here. As the reference.
        Array* highPool = new Array();
        if (_vZmmOnly != (Map*)0 && _vZmmOnly.count() > (u32)0)
            for (u32 r = (u32)31; r >= (u32)16; r = r - (u32)1)
                highPool.add((Object*)Number.withU32(r));
        Array* active = new Array();
        Map* regOf = new Map();
        for (u32 c = (u32)0; c < classes.count(); c = c + (u32)1)
            {
            IRValue* cls = (IRValue*)classes.get(c);
            i32 start = ((Number*)lo.get((Hashable*)cls)).asI32();
            Array* still = new Array();
            for (u32 a = (u32)0; a < active.count(); a = a + (u32)1)
                {
                IRValue* av = (IRValue*)active.get(a);
                if (((Number*)hi.get((Hashable*)av)).asI32() < start)
                    vecRelease(regOf.get((Hashable*)av), freePool, highPool);
                else
                    still.add((Object*)av);
                }
            active = still;
            bool wideOnly = _vZmmOnly != (Map*)0 && inMap(_vZmmOnly, cls);
            // Exhaustion is a HARD failure, never a silent reuse of a live
            // register (#1198): the caller retries with remat, then errors.
            if (freePool.count() == (u32)0 && !(wideOnly && highPool.count() > (u32)0))
                {
                if (!remat)
                    return (Map*)0;
                // The candidate that ends last (then starts last) among the
                // live and this one, as the arm64 back end.
                IRValue* victim = (IRValue*)0;
                i32 far = (i32)0 - (i32)1;
                i32 farLo = (i32)0 - (i32)1;
                if (inMap(_vSpillable, cls) || inMap(_vPhiSpillable, cls))
                    {
                    victim = cls;
                    far = ((Number*)hi.get((Hashable*)cls)).asI32();
                    farLo = ((Number*)lo.get((Hashable*)cls)).asI32();
                    }
                for (u32 a = (u32)0; a < active.count(); a = a + (u32)1)
                    {
                    IRValue* av = (IRValue*)active.get(a);
                    if (!inMap(_vSpillable, av) && !inMap(_vPhiSpillable, av))
                        continue;
                    i32 h = ((Number*)hi.get((Hashable*)av)).asI32();
                    i32 l = ((Number*)lo.get((Hashable*)av)).asI32();
                    if (h > far || (h == far && l > farLo))
                        {
                        far = h;
                        farLo = l;
                        victim = av;
                        }
                    }
                if (victim == (IRValue*)0)
                    return (Map*)0;
                // A constant is made again where it is read; anything else
                // lives in its own frame slot, reloaded where it is read. A phi
                // class's members share its slot: each is stored where it is
                // defined, and the edges, which move nothing between members
                // of one class, need no copy.
                if (inMap(_vRematOf, victim))
                    _vRemat.set((Hashable*)victim, _vRematOf.get((Hashable*)victim));
                else
                    {
                    _vSpill.set((Hashable*)victim, (Object*)victim);
                    if (inMap(_vPhiSpillable, victim))
                        {
                        Array* ck = _vecClass.allKeys();
                        for (u32 q = (u32)0; q < ck.count(); q = q + (u32)1)
                            {
                            IRValue* m = (IRValue*)ck.get(q);
                            if ((IRValue*)_vecClass.get((Hashable*)m) != victim)
                                continue;
                            _vSpill.set((Hashable*)m, (Object*)m);
                            _vSpillAlias.set((Hashable*)m, (Object*)victim);
                            }
                        }
                    }
                if (victim == cls)
                    continue;
                vecRelease(regOf.get((Hashable*)victim), freePool, highPool);
                regOf.remove((Hashable*)victim);
                active.remove((Object*)victim);
                }
            // TWO-ADDRESS COALESCING. x86 vector ops are destructive, so when
            // the result takes a different register from a source that DIES at
            // this instruction the emitter must copy — the movdqa arm64 never
            // needs, being three-address. Linear scan will not reuse the source
            // because it frees a register only when `hi < start`, and here the
            // source dies exactly AT the position the result is born, which for
            // a two-address op is precisely when reuse is correct.
            Object* r = (Object*)0;
            Object* dobj = defOfCls.get((Hashable*)cls);
            if (dobj != (Object*)0 && !vecHasCls(phiCls, cls))
                {
                IRInsn* def = (IRInsn*)dobj;
                if (!def.isOp(opVLoad) && def.ops().count() >= 1)
                    {
                    IROperand* o0 = (IROperand*)def.ops().get((u32)0);
                    if (o0.kind() == (u8)OPK_USE && o0.val() != (IRValue*)0)
                        {
                        IRValue* acls = classOfVec(o0.val());
                        Object* ahi = hi.get((Hashable*)acls);
                        if (acls != cls && !vecHasCls(phiCls, acls)
                            && regOf.get((Hashable*)acls) != (Object*)0
                            && ahi != (Object*)0 && ((Number*)ahi).asI32() == start
                            && vecHasCls(active, acls)
                            && (((Number*)regOf.get((Hashable*)acls)).asU32() < (u32)16 || wideOnly))
                            {
                            r = regOf.get((Hashable*)acls);
                            active.remove((Object*)acls); // its interval ends here
                            }
                        }
                    }
                }
            if (r == (Object*)0 && wideOnly && highPool.count() > (u32)0)
                {
                r = (Object*)highPool.get(highPool.count() - (u32)1);
                highPool.removeAt(highPool.count() - (u32)1);
                }
            if (r == (Object*)0)
                {
                r = (Object*)freePool.get(freePool.count() - (u32)1);
                freePool.removeAt(freePool.count() - (u32)1);
                }
            regOf.set((Hashable*)cls, r);
            active.add((Object*)cls);
            sortByEnd(active, hi);
            }
        return regOf;
        }

    // A register back to its pool: zmm16-31 to the high one.
    void vecRelease(Object* r, Array* freePool, Array* highPool)
        {
        if (((Number*)r).asU32() >= (u32)16)
            highPool.add(r);
        else
            freePool.add(r);
        }

    // The phi classes that may live in a frame slot (#307): those whose edges
    // move nothing between registers, so that with the whole class in one slot
    // no edge needs a copy. The phi heads its own class, every value it takes
    // is a member, every member is an instruction's result (not a phi, not
    // folded into its reader), and neither the phi nor a member is read by
    // another phi or a terminator. As the reference.
    Map* vecPhiSpillCandidates(IRFunc* fn)
        {
        Map* r = new Map();
        Map* defined = new Map();
        Map* termRead = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() != (IRValue*)0)
                    defined.set((Hashable*)n.res(), (Object*)n.res());
                }
            IRInsn* t = bb.term();
            for (u32 k = (u32)0; t != (IRInsn*)0 && k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                    termRead.set((Hashable*)o.val(), (Object*)o.val());
                }
            }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            Array* ps = ((IRBlock*)fn.blocks().get(b)).phis();
            for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
                {
                IRInsn* p = (IRInsn*)ps.get(i);
                IRValue* c = p.res();
                if (c == (IRValue*)0 || !isVecTy(c.ty()))
                    continue;
                if (_vecClass.get((Hashable*)c) != (Object*)0 || inMap(termRead, c) || isFolded(c))
                    continue;
                bool ok = true;
                for (u32 k = (u32)0; ok && k < p.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)p.ops().get(k);
                    if (o.kind() == (u8)OPK_BLOCK)
                        continue;
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0
                        || (IRValue*)_vecClass.get((Hashable*)o.val()) != c)
                        ok = false;
                    }
                Array* ck = _vecClass.allKeys();
                for (u32 q = (u32)0; ok && q < ck.count(); q = q + (u32)1)
                    {
                    IRValue* m = (IRValue*)ck.get(q);
                    if ((IRValue*)_vecClass.get((Hashable*)m) != c)
                        continue;
                    if (!inMap(defined, m) || inMap(termRead, m) || isFolded(m))
                        ok = false;
                    }
                for (u32 qb = (u32)0; ok && qb < fn.blocks().count(); qb = qb + (u32)1)
                    {
                    Array* qs = ((IRBlock*)fn.blocks().get(qb)).phis();
                    for (u32 j = (u32)0; ok && j < qs.count(); j = j + (u32)1)
                        {
                        IRInsn* q = (IRInsn*)qs.get(j);
                        if (q == p)
                            continue;
                        for (u32 k = (u32)0; ok && k < q.ops().count(); k = k + (u32)1)
                            {
                            IROperand* o = (IROperand*)q.ops().get(k);
                            if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0
                                && (o.val() == c || (IRValue*)_vecClass.get((Hashable*)o.val()) == c))
                                ok = false;
                            }
                        }
                    }
                if (ok)
                    r.set((Hashable*)c, (Object*)c);
                }
            }
        return r;
        }

    // The classes that are one constant's splat and nothing else (no phi, no
    // other member), each mapped to the constant operand.
    Map* vecRematCandidates(IRFunc* fn, Array* vecVals, Array* phiCls)
        {
        Map* r = new Map();
        Map* members = new Map();
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)vecVals.get(i);
            IRValue* c = classOfVec(v);
            if (c != v)
                members.set((Hashable*)c, (Object*)c);
            }
        Map* consts = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.isOp(opConst) && n.res() != (IRValue*)0 && n.ops().count() >= 1)
                    {
                    IROperand* k = (IROperand*)n.ops().get((u32)0);
                    if (k.kind() == (u8)OPK_IMMI || k.kind() == (u8)OPK_IMMF)
                        consts.set((Hashable*)n.res(), (Object*)n);
                    }
                }
            }
        // A value a vector phi reads keeps a register: the edge copy moves it
        // from one (#220: an entry value kept apart from its phi was a splat
        // made where read, which no edge copy made, and the phi started from
        // whatever its register held).
        Map* phiIn = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            Array* ps = ((IRBlock*)fn.blocks().get(b)).phis();
            for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
                {
                IRInsn* p = (IRInsn*)ps.get(i);
                if (p.res() == (IRValue*)0 || !isVecTy(p.res().ty()))
                    continue;
                for (u32 k = (u32)0; k < p.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)p.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                        phiIn.set((Hashable*)o.val(), (Object*)o.val());
                    }
                }
            }
        for (u32 i = (u32)0; i < vecVals.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)vecVals.get(i);
            if (classOfVec(v) == v && !inMap(members, v) && !vecHasCls(phiCls, v) && !inMap(phiIn, v))
                _vSpillable.set((Hashable*)v, (Object*)v);
            }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opVSplat) || n.res() == (IRValue*)0 || n.ops().count() < 1)
                    continue;
                IRValue* v = n.res();
                if (classOfVec(v) != v || inMap(members, v) || vecHasCls(phiCls, v) || inMap(phiIn, v))
                    continue;
                IROperand* o = (IROperand*)n.ops().get((u32)0);
                IROperand* k = (IROperand*)0;
                if (o.kind() == (u8)OPK_IMMI || o.kind() == (u8)OPK_IMMF)
                    k = o;
                else if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                    {
                    IRInsn* d = (IRInsn*)consts.get((Hashable*)o.val());
                    if (d != (IRInsn*)0)
                        k = (IROperand*)d.ops().get((u32)0);
                    }
                // A float constant other than +0.0 is not made again: the
                // splat reads a float through loadF, which has only a value's
                // slot or home to read, and made every such constant 0.0
                // (#307). Such a splat is spilled instead. As the reference.
                if (k != (IROperand*)0 && k.kind() == (u8)OPK_IMMF && !isZeroFpHex(k))
                    k = (IROperand*)0;
                if (k != (IROperand*)0)
                    r.set((Hashable*)v, (Object*)k);
                }
            }
        return r;
        }

    static bool inMap(Map* m, IRValue* v)
        {
        return m != (Map*)0 && v != (IRValue*)0 && m.get((Hashable*)v) != (Object*)0;
        }

    // Membership by identity; `hasValue` lives in Opt.xc and is not in scope.
    bool vecHasCls(Array* a, IRValue* v)
        {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if ((IRValue*)a.get(i) == v)
                return true;
        return false;
        }

    IRValue* classOfVec(IRValue* v)
        {
        Object* c = _vecClass.get((Hashable*)v);
        return c == (Object*)0 ? v : (IRValue*)c;
        }

    static void collectVecs(Array* into, Array* list)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)list.get(i);
            if (n.res() != (IRValue*)0 && isVecTy(n.res().ty()) && !hasVal(into, n.res()))
                into.add((Object*)n.res());
            }
        }

    static bool hasVal(Array* a, IRValue* v)
        {
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if ((IRValue*)a.get(i) == v)
                return true;
        return false;
        }

    i32 touchList(Array* list, Array* vecVals, Array* classes, Map* lo, Map* hi, i32 pos)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            pos = touchInsn((IRInsn*)list.get(i), vecVals, classes, lo, hi, pos);
        return pos;
        }

    i32 touchInsn(IRInsn* n, Array* vecVals, Array* classes, Map* lo, Map* hi, i32 pos)
        {
        if (n.res() != (IRValue*)0)
            touchVec(n.res(), vecVals, classes, lo, hi, pos);
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                touchVec(o.val(), vecVals, classes, lo, hi, pos);
            }
        return pos + (i32)1;
        }

    void touchVec(IRValue* v, Array* vecVals, Array* classes, Map* lo, Map* hi, i32 pos)
        {
        if (!hasVal(vecVals, v))
            return;
        IRValue* cls = classOfVec(v);
        Object* l = lo.get((Hashable*)cls);
        if (l == (Object*)0)
            {
            classes.add((Object*)cls);
            lo.set((Hashable*)cls, (Object*)Number.withI32(pos));
            hi.set((Hashable*)cls, (Object*)Number.withI32(pos));
            return;
            }
        if (pos < ((Number*)l).asI32())
            lo.set((Hashable*)cls, (Object*)Number.withI32(pos));
        if (pos > ((Number*)hi.get((Hashable*)cls)).asI32())
            hi.set((Hashable*)cls, (Object*)Number.withI32(pos));
        }

    static void sortByStart(Array* a, Map* key)
        {
        sortByKey(a, key);
        }
    static void sortByEnd(Array* a, Map* key)
        {
        sortByKey(a, key);
        }

    // Stable sort on the interval endpoint, n log n (#540; it was an insertion
    // sort). Each key is read once and offset by 2^31, so the unsigned order
    // of the offset keys is the signed order of the endpoints.
    static void sortByKey(Array* a, Map* key)
        {
        Array* keys = new Array();
        for (u32 i = 0; i < a.count(); i = i + 1)
            {
            i32 k = ((Number*)key.get((Hashable*)(IRValue*)a.get(i))).asI32();
            keys.add((Object*)Number.withU32((u32)k ^ (u32)$80000000));
            }
        SortStable.byU32(a, keys);
        }

    // ── Aggregate returns ────────────────────────────────────────────────
    //
    // Win64 returns anything over 8 bytes through the hidden sret pointer, so
    // whatever reaches the register path there is at most 8 bytes and lives
    // entirely in rax. System V returns up to 16 in rax:rdx.
    void aggToRetRegs(IRValue* v)
        {
        if (!hasSlot(v))
            return;
        u32 off = slotOf(v);
        _out.appendFormat("\tmov\trax, [rbp-%lu]\n", off);
        if (!_win64 && aggSize(layoutOf(v.ty())) > (u32)8)
            _out.appendFormat("\tmov\trdx, [rbp-%lu]\n", off - (u32)8);
        }

    void aggFromRetRegs(IRValue* res)
        {
        if (!hasSlot(res))
            return;
        u32 off = slotOf(res);
        _out.appendFormat("\tmov\t[rbp-%lu], rax\n", off);
        if (!_win64 && aggSize(layoutOf(res.ty())) > (u32)8)
            _out.appendFormat("\tmov\t[rbp-%lu], rdx\n", off - (u32)8);
        }

    // The hidden result (Win64 >8B, System V >16B MEMORY class): copy the
    // struct through the caller's pointer, saved at entry, then return that
    // pointer in rax — both ABIs require it there.
    void returnAggViaSret(IRValue* v)
        {
        _out.appendFormat("\tmov\trax, [rbp-%lu]\n", _sretOff);
        if (hasSlot(v))
            {
            u32 q = (aggSize(layoutOf(v.ty())) + (u32)7) / (u32)8;
            for (u32 k = (u32)0; k < q; k = k + (u32)1)
                {
                _out.appendFormat("\tmov\tr10, [rbp-%lu]\n", slotOf(v) - (u32)8 * k);
                _out.appendFormat("\tmov\t[rax+%lu], r10\n", (u32)8 * k);
                }
            }
        _out.appendFormat("\tmov\trax, [rbp-%lu]\n", _sretOff);
        }

    // ── ARC, weak refs, aggregates, virtual dispatch ─────────────────────
    //
    // A u16 refcount two bytes before the object. Anything below 0x10000 is
    // skipped: sentinels and non-heap addresses are not refcounted objects, and
    // a real heap object lives far above that.
    u32 _arcLabel;

    static String* arg0Reg(bool win64)
        {
        return String.withCString(win64 ? "rcx" : "rdi");
        }
    static String* arg1Reg(bool win64)
        {
        return String.withCString(win64 ? "rdx" : "rsi");
        }

    // A fixed-target runtime call. Win64 requires the caller to reserve the
    // 32-byte shadow store around it; System V is a bare call. The argument
    // registers must already be loaded — this only frames the call.
    // A call's stack area (its arguments, win64's 32-byte home space): below
    // rsp for the call, given back after it. Under win64's unwind tables
    // (_seh) rsp stays where the prologue left it, so the largest of a
    // function's areas is part of its frame instead (_sehResv).
    void rspReserve(u32 n)
        {
        if (_seh)
            {
            if (n > _sehResv) _sehResv = n;
            return;
            }
        _out.appendFormat("\tsub\trsp, %lu\n", n);
        }

    void rspRelease(u32 n)
        {
        if (_seh)
            return;
        _out.appendFormat("\tadd\trsp, %lu\n", n);
        }

    void emitRTCall(String* target)
        {
        if (_win64)
            {
            rspReserve((u32)32);
            _out.appendFormat("\tcall\t%s\n", target.cString());
            rspRelease((u32)32);
            }
        else
            _out.appendFormat("\tcall\t%s\n", target.cString());
        }

    // Does anything in this module call the runtime's thread-create primitive?
    // The instruction stream is the question, not the symbol table — a symbol
    // outlives the calls to it.
    // Does the module have a function of this name (a clone the prune kept)?
    static bool hasString(Array* list, String* s)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            if (((String*)list.get(i)).equals(s))
                return true;
        return false;
        }

    // The x86-64 matrix kernel, one body per vector tier. Text identical to the
    // reference's xtX86GemmKernel, which carries the full contract: k in order,
    // multiplied then added (fused only for a `_fast` name), scalar tail with mulss/addss, K in
    // blocks of 256 with C holding the partial sums between them, and a
    // return of 0 (the loop runs) on a 32-bit index wrap, overlapping rows of C,
    // C overlapping A or B, or a NaN in A or B.
    // fused (a `_fast` name, #993): at the AVX tiers each step of a sum is
    // one vfmadd231, the vector body's and the scalar tail's alike, still in k
    // order, so each element is clang's -mfma loop's bit for bit (a NaN in A
    // or B still returns 0, and the fused loop runs). The base tier ignores it.
    // The bf16 matrix kernel (#154): C[i,j] = the f32 sum over k of A[i,k]
    // times B[k,j], A's and B's elements bf16. Exact: a bf16 widens to f32 by
    // a shift, each product is the loop's, and the sums are added in k order,
    // multiply then add (never fused), so every tier gives the loop's answer;
    // a NaN in A or B returns 0 (the loop runs) so its payload is the loop's.
    // Checks and contract as x86GemmKernel's. 8 (avx2) or 16 (avx512)
    // columns at a time, the rest (and the base tier) one at a time. The
    // `_fast` name is this kernel until its AMX and VNNI-BF16 tiers.
    String* x86GemmBf16Kernel(String* tier, String* sym)
        {
        bool v512 = tier.equals(String.withCString("avx512"));
        bool vex = v512 || tier.equals(String.withCString("avx2"));
        u8* R = v512 ? "zmm" : "ymm";
        u8* W = v512 ? "ymmword" : "xmmword";
        i32 vl = v512 ? (i32)16 : (i32)8;
        i32 vb = vl * (i32)4;
        String* LS = String.withCString(".Lxg_");
        for (u32 i = (u32)0; i < sym.byteLength(); i = i + (u32)1)
            LS.appendByte(sym.byteAt(i) == (u8)'$' ? (u8)'_' : sym.byteAt(i));
        u8* l = LS.cString();
        String* o = new String();
        o.appendFormat("\t.text\n\t.p2align 4\n%s:\n", sym.cString());
        o.appendCString("\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n\tmov\tr12, rdi\n\tmov\tr13, rsi\n\tmov\tr14, rdx\n\tmov\tr15d, ecx\n\tmov\trbx, rcx\n\tshr\trbx, 32\n");
        o.appendFormat("\tmov\tebp, r8d\n\tmov\tr10d, r9d\n\tmov\tr11d, [rsp+56]\n\tmov\tedi, [rsp+64]\n\ttest\tr15, r15\n\tjz\t%s_one\n\ttest\trbx, rbx\n\tjz\t%s_one\n\tcmp\trdi, rbx\n\tjb\t%s_zero\n\tlea\trcx, [r15-1]\n\timul\trcx, rdi\n", l, l, l);
        o.appendFormat("\tadd\trcx, rbx\n\tlea\trdx, [rcx-1]\n\tshr\trdx, 32\n\tjnz\t%s_zero\n\tlea\trsi, [r14 + rcx*4]\n\ttest\trbp, rbp\n\tjz\t%s_go\n\tlea\trdx, [r15-1]\n\timul\trdx, r10\n\tadd\trdx, rbp\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n", l, l);
        o.appendFormat("\tjnz\t%s_zero\n\tlea\trdx, [r12 + rdx*2]\n\tcmp\tr14, rdx\n\tjae\t%s_na\n\tcmp\tr12, rsi\n\tjb\t%s_zero\n%s_na:\n\tlea\trdx, [rbp-1]\n\timul\trdx, r11\n\tadd\trdx, rbx\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n", l, l, l, l);
        o.appendFormat("\tjnz\t%s_zero\n\tlea\trdx, [r13 + rdx*2]\n\tcmp\tr14, rdx\n\tjae\t%s_nb\n\tcmp\tr13, rsi\n\tjb\t%s_zero\n%s_nb:\n\txor\tr8d, r8d\n%s_sa:\n\tmov\tr9, r8\n\timul\tr9, r10\n\tlea\tr9, [r12 + r9*2]\n", l, l, l, l, l);
        o.appendFormat("\txor\tecx, ecx\n%s_sac:\n\tcmp\trcx, rbp\n\tjae\t%s_san\n\tmovzx\teax, word ptr [r9 + rcx*2]\n\tand\teax, 32767\n\tcmp\teax, 32640\n\tja\t%s_zero\n\tinc\trcx\n\tjmp\t%s_sac\n%s_san:\n\tinc\tr8\n", l, l, l, l, l);
        o.appendFormat("\tcmp\tr8, r15\n\tjb\t%s_sa\n\txor\tr8d, r8d\n%s_sb:\n\tmov\tr9, r8\n\timul\tr9, r11\n\tlea\tr9, [r13 + r9*2]\n\txor\tecx, ecx\n%s_sbc:\n\tcmp\trcx, rbx\n\tjae\t%s_sbn\n\tmovzx\teax, word ptr [r9 + rcx*2]\n", l, l, l, l);
        o.appendFormat("\tand\teax, 32767\n\tcmp\teax, 32640\n\tja\t%s_zero\n\tinc\trcx\n\tjmp\t%s_sbc\n%s_sbn:\n\tinc\tr8\n\tcmp\tr8, rbp\n\tjb\t%s_sb\n%s_go:\n\tshl\trdi, 2\n\tadd\tr10, r10\n", l, l, l, l, l);
        o.appendCString("\tadd\tr11, r11\n\tpush\tr15\n");
        if (vex)
            o.appendFormat("\ttest\trbp, rbp\n\tjz\t%s_jz\n\tsub\trsp, 16448\n\tmov\tqword ptr [rsp], 0\n%s_jv:\n\tmov\trcx, [rsp]\n\tlea\trsi, [rcx+%d]\n\tcmp\trsi, rbx\n\tja\t%s_j0v\n\tmov\tqword ptr [rsp+8], 0\n%s_kb:\n\tmov\trax, [rsp+8]\n", l, l, vl, l, l);
        if (vex)
            o.appendFormat("\tcmp\trax, rbp\n\tjae\t%s_kbd\n\tlea\trdx, [rax+256]\n\tcmp\trdx, rbp\n\tjbe\t%s_kc\n\tmov\trdx, rbp\n%s_kc:\n\tmov\t[rsp+16], rdx\n\tmov\trcx, [rsp]\n\tmov\tr9, rax\n\timul\tr9, r11\n\tadd\tr9, r13\n", l, l, l);
        if (vex)
            o.appendFormat("\tlea\tr9, [r9 + rcx*2]\n\tlea\tr8, [rsp+64]\n%s_pk:\n\tcmp\trax, rdx\n\tjae\t%s_pkd\n\tvpmovzxwd\t%s2, %s ptr [r9]\n\tvpslld\t%s2, %s2, 16\n\tvmovups\t%sword ptr [r8], %s2\n\tadd\tr9, r11\n\tadd\tr8, %d\n\tinc\trax\n\tjmp\t%s_pk\n", l, l, R, W, R, R, R, R, vb, l);
        if (vex)
            o.appendFormat("%s_pkd:\n\tmov\t[rsp+24], rdi\n\txor\tr8d, r8d\n\tmov\tr15, [rsp+8]\n\tlea\tr15, [r12 + r15*2]\n\tmov\trsi, [rsp]\n\tlea\trsi, [r14 + rsi*4]\n%s_v4:\n\tlea\trax, [r8+4]\n\tcmp\trax, [rsp+16448]\n\tja\t%s_v1\n\tcmp\tqword ptr [rsp+8], 0\n", l, l, l);
        if (vex)
            o.appendFormat("\tjne\t%s_v4l\n\tvxorps\t%s0, %s0, %s0\n\tvxorps\t%s3, %s3, %s3\n\tvxorps\t%s4, %s4, %s4\n\tvxorps\t%s5, %s5, %s5\n\tjmp\t%s_v4z\n%s_v4l:\n\tmov\trcx, [rsp+24]\n\tvmovups\t%s0, %sword ptr [rsi]\n\tvmovups\t%s3, %sword ptr [rsi + rcx]\n\tlea\trax, [rsi + rcx*2]\n\tvmovups\t%s4, %sword ptr [rax]\n", l, R, R, R, R, R, R, R, R, R, R, R, R, l, l, R, R, R, R, R, R);
        if (vex)
            o.appendFormat("\tvmovups\t%s5, %sword ptr [rax + rcx]\n%s_v4z:\n\tlea\tr9, [rsp+64]\n\tmov\trdx, [rsp+8]\n\tmov\trax, r15\n\tlea\trdi, [r15 + r10*2]\n%s_k4:\n\tcmp\trdx, [rsp+16]\n\tjae\t%s_k4e\n\tvmovups\t%s2, %sword ptr [r9]\n\tmovzx\tecx, word ptr [rax]\n\tshl\tecx, 16\n", R, R, l, l, l, R, R);
        if (vex)
            o.appendFormat("\tvmovd\txmm1, ecx\n\tvbroadcastss\t%s1, xmm1\n\tvmulps\t%s1, %s1, %s2\n\tvaddps\t%s0, %s0, %s1\n\tmovzx\tecx, word ptr [rax + r10]\n\tshl\tecx, 16\n\tvmovd\txmm1, ecx\n\tvbroadcastss\t%s1, xmm1\n\tvmulps\t%s1, %s1, %s2\n\tvaddps\t%s3, %s3, %s1\n\tmovzx\tecx, word ptr [rdi]\n\tshl\tecx, 16\n", R, R, R, R, R, R, R, R, R, R, R, R, R, R);
        if (vex)
            o.appendFormat("\tvmovd\txmm1, ecx\n\tvbroadcastss\t%s1, xmm1\n\tvmulps\t%s1, %s1, %s2\n\tvaddps\t%s4, %s4, %s1\n\tmovzx\tecx, word ptr [rdi + r10]\n\tshl\tecx, 16\n\tvmovd\txmm1, ecx\n\tvbroadcastss\t%s1, xmm1\n\tvmulps\t%s1, %s1, %s2\n\tvaddps\t%s5, %s5, %s1\n\tadd\tr9, %d\n\tadd\trax, 2\n", R, R, R, R, R, R, R, R, R, R, R, R, R, R, vb);
        if (vex)
            o.appendFormat("\tadd\trdi, 2\n\tinc\trdx\n\tjmp\t%s_k4\n%s_k4e:\n\tmov\trcx, [rsp+24]\n\tvmovups\t%sword ptr [rsi], %s0\n\tvmovups\t%sword ptr [rsi + rcx], %s3\n\tlea\trax, [rsi + rcx*2]\n\tvmovups\t%sword ptr [rax], %s4\n\tvmovups\t%sword ptr [rax + rcx], %s5\n\tlea\tr15, [r15 + r10*4]\n\tlea\trsi, [rsi + rcx*4]\n", l, l, R, R, R, R, R, R, R, R);
        if (vex)
            o.appendFormat("\tadd\tr8, 4\n\tjmp\t%s_v4\n%s_v1:\n\tmov\trdi, [rsp+24]\n%s_vr:\n\tcmp\tr8, [rsp+16448]\n\tjae\t%s_vrd\n\tcmp\tqword ptr [rsp+8], 0\n\tjne\t%s_vl\n\tvxorps\t%s0, %s0, %s0\n\tjmp\t%s_vz\n%s_vl:\n", l, l, l, l, l, R, R, R, l, l);
        if (vex)
            o.appendFormat("\tvmovups\t%s0, %sword ptr [rsi]\n%s_vz:\n\tlea\tr9, [rsp+64]\n\tmov\trdx, [rsp+8]\n\tmov\trax, r15\n%s_kv:\n\tcmp\trdx, [rsp+16]\n\tjae\t%s_kve\n\tmovzx\tecx, word ptr [rax]\n\tshl\tecx, 16\n\tvmovd\txmm1, ecx\n\tvbroadcastss\t%s1, xmm1\n", R, R, l, l, l, R);
        if (vex)
            o.appendFormat("\tvmulps\t%s2, %s1, %sword ptr [r9]\n\tvaddps\t%s0, %s0, %s2\n\tadd\tr9, %d\n\tadd\trax, 2\n\tinc\trdx\n\tjmp\t%s_kv\n%s_kve:\n\tvmovups\t%sword ptr [rsi], %s0\n\tadd\tr15, r10\n\tadd\trsi, rdi\n\tinc\tr8\n\tjmp\t%s_vr\n", R, R, R, R, R, R, vb, l, l, R, R, l);
        if (vex)
            o.appendFormat("%s_vrd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+8], rax\n\tjmp\t%s_kb\n%s_kbd:\n\tadd\tqword ptr [rsp], %d\n\tjmp\t%s_jv\n%s_j0v:\n\tmov\trcx, [rsp]\n\tadd\trsp, 16448\n\tjmp\t%s_j1\n", l, l, l, vl, l, l, l);
        o.appendFormat("%s_jz:\n\txor\tecx, ecx\n%s_j1:\n\tpush\trcx\n\txor\tr8d, r8d\n%s_i:\n\tmov\trcx, [rsp]\n%s_js:\n\tcmp\trcx, rbx\n\tjae\t%s_jd\n\txorps\txmm0, xmm0\n\txor\tedx, edx\n", l, l, l, l, l);
        o.appendFormat("\tlea\tr9, [r13 + rcx*2]\n%s_ks:\n\tcmp\trdx, rbp\n\tjae\t%s_kse\n\tmovzx\tesi, word ptr [r12 + rdx*2]\n\tshl\tesi, 16\n\tmovd\txmm1, esi\n\tmovzx\tesi, word ptr [r9]\n\tshl\tesi, 16\n\tmovd\txmm2, esi\n\tmulss\txmm1, xmm2\n\taddss\txmm0, xmm1\n", l, l);
        o.appendFormat("\tadd\tr9, r11\n\tinc\trdx\n\tjmp\t%s_ks\n%s_kse:\n\tmovss\tdword ptr [r14 + rcx*4], xmm0\n\tinc\trcx\n\tjmp\t%s_js\n%s_jd:\n\tadd\tr12, r10\n\tadd\tr14, rdi\n\tinc\tr8\n\tcmp\tr8, [rsp+8]\n", l, l, l, l);
        o.appendFormat("\tjb\t%s_i\n\tpop\trcx\n\tpop\tr15\n", l);
        if (vex)
            o.appendCString("\tvzeroupper\n");
        o.appendFormat("%s_one:\n\tmov\teax, 1\n\tjmp\t%s_ret\n%s_zero:\n\txor\teax, eax\n%s_ret:\n\tpop\tr15\n\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n", l, l, l, l);
        o.appendCString("\tret\n");
        return o;
        }

    // The bf16 kernel's `_fast` body at the AVX-512 tier (:goal(speed), #154):
    // a one-time choice like the int8 kernels' (the byte at _vs: 3 AMX, 1
    // AVX512-BF16, 2 the exact kernel), each unit chosen only where CPUID (and
    // for AMX XCR0 and Linux) allow it and a self-test on small integers, whose
    // sums are exact in any order, agrees. AMX: 32x32 blocks, 512 k at a time,
    // A and B copied with zeros past K (B in k pairs). VNNI-BF16: 16 columns
    // at a time, vdpbf16ps on B in k pairs, K's last odd k multiplied and
    // added. Edges, and the exact choice, through the exact kernel's loops
    // over a range of rows from a first column. The units add a pair's (AMX:
    // a row's) products in their own order and flush subnormals, so results
    // may differ from the exact kernel's in the last bits, as :goal(speed)
    // allows. XC_MATMUL_KERNEL=vnni|exact narrows the choice; XC_MATMUL_NOTE
    // names it.
    String* x86GemmBf16FastKernel(String* sym)
        {
        String* LS = String.withCString(".Lxg_");
        for (u32 i = (u32)0; i < sym.byteLength(); i = i + (u32)1)
            LS.appendByte(sym.byteAt(i) == (u8)'$' ? (u8)'_' : sym.byteAt(i));
        u8* l = LS.cString();
        String* o = new String();
        o.appendFormat("\t.text\n\t.p2align 4\n%s:\n", sym.cString());
        o.appendCString("\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n\tmov\tr12, rdi\n\tmov\tr13, rsi\n\tmov\tr14, rdx\n\tmov\tr15d, ecx\n\tmov\trbx, rcx\n\tshr\trbx, 32\n");
        o.appendFormat("\tmov\tebp, r8d\n\tmov\tr10d, r9d\n\tmov\tr11d, [rsp+56]\n\tmov\tedi, [rsp+64]\n\ttest\tr15, r15\n\tjz\t%s_one\n\ttest\trbx, rbx\n\tjz\t%s_one\n\tcmp\trdi, rbx\n\tjb\t%s_zero\n\tlea\trcx, [r15-1]\n\timul\trcx, rdi\n", l, l, l);
        o.appendFormat("\tadd\trcx, rbx\n\tlea\trdx, [rcx-1]\n\tshr\trdx, 32\n\tjnz\t%s_zero\n\tlea\trsi, [r14 + rcx*4]\n\ttest\trbp, rbp\n\tjz\t%s_go\n\tlea\trdx, [r15-1]\n\timul\trdx, r10\n\tadd\trdx, rbp\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n", l, l);
        o.appendFormat("\tjnz\t%s_zero\n\tlea\trdx, [r12 + rdx*2]\n\tcmp\tr14, rdx\n\tjae\t%s_na\n\tcmp\tr12, rsi\n\tjb\t%s_zero\n%s_na:\n\tlea\trdx, [rbp-1]\n\timul\trdx, r11\n\tadd\trdx, rbx\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n", l, l, l, l);
        o.appendFormat("\tjnz\t%s_zero\n\tlea\trdx, [r13 + rdx*2]\n\tcmp\tr14, rdx\n\tjae\t%s_nb\n\tcmp\tr13, rsi\n\tjb\t%s_zero\n%s_nb:\n\txor\tr8d, r8d\n%s_sa:\n\tmov\tr9, r8\n\timul\tr9, r10\n\tlea\tr9, [r12 + r9*2]\n", l, l, l, l, l);
        o.appendFormat("\txor\tecx, ecx\n%s_sac:\n\tcmp\trcx, rbp\n\tjae\t%s_san\n\tmovzx\teax, word ptr [r9 + rcx*2]\n\tand\teax, 32767\n\tcmp\teax, 32640\n\tja\t%s_zero\n\tinc\trcx\n\tjmp\t%s_sac\n%s_san:\n\tinc\tr8\n", l, l, l, l, l);
        o.appendFormat("\tcmp\tr8, r15\n\tjb\t%s_sa\n\txor\tr8d, r8d\n%s_sb:\n\tmov\tr9, r8\n\timul\tr9, r11\n\tlea\tr9, [r13 + r9*2]\n\txor\tecx, ecx\n%s_sbc:\n\tcmp\trcx, rbx\n\tjae\t%s_sbn\n\tmovzx\teax, word ptr [r9 + rcx*2]\n", l, l, l, l);
        o.appendFormat("\tand\teax, 32767\n\tcmp\teax, 32640\n\tja\t%s_zero\n\tinc\trcx\n\tjmp\t%s_sbc\n%s_sbn:\n\tinc\tr8\n\tcmp\tr8, rbp\n\tjb\t%s_sb\n%s_go:\n\tshl\trdi, 2\n\tadd\tr10, r10\n", l, l, l, l, l);
        o.appendFormat("\tadd\tr11, r11\n\tpush\tr15\n\ttest\trbp, rbp\n\tjz\t%s_x\n\tmovzx\teax, byte ptr [rip + %s_vs]\n\ttest\teax, eax\n\tjnz\t%s_vk0\n\tmov\tr8, rbx\n\tmov\teax, 7\n\tmov\tecx, 1\n\tcpuid\n\tmov\tr9d, 2\n", l, l, l);
        o.appendFormat("\tbt\teax, 5\n\tjnc\t%s_p0\n\tmov\tr9d, 1\n%s_p0:\n\tmov\teax, 7\n\txor\tecx, ecx\n\tcpuid\n\tmov\trbx, r8\n\tbt\tedx, 22\n\tjnc\t%s_pv\n\tbt\tedx, 24\n\tjnc\t%s_pv\n", l, l, l, l);
        o.appendFormat("\txor\tecx, ecx\n\txgetbv\n\tand\teax, 393216\n\tcmp\teax, 393216\n\tjne\t%s_pv\n\tsub\trsp, 8192\n\tmov\t[rsp+8176], r11\n\tmov\t[rsp+8168], rdi\n\tmov\t[rsp+8160], r9\n\tmov\teax, 158\n\tmov\tedi, 4131\n\tmov\tesi, 18\n", l);
        o.appendFormat("\tsyscall\n\tmov\tr11, [rsp+8176]\n\tmov\trdi, [rsp+8168]\n\tmov\tr9, [rsp+8160]\n\ttest\trax, rax\n\tjnz\t%s_pf\n\tcall\t%s_gen\n\tldtilecfg\t[rip + %s_tc]\n\tmov\tr8d, 64\n\ttileloadd\ttmm4, [rsp + r8 + 8]\n\tlea\trax, [rsp+1032]\n\ttileloadd\ttmm6, [rax + r8]\n", l, l, l);
        o.appendFormat("\ttilezero\ttmm0\n\ttdpbf16ps\ttmm0, tmm4, tmm6\n\tlea\trax, [rsp+2056]\n\ttilestored\t[rax + r8], tmm0\n\ttilerelease\n\tcall\t%s_chk\n\tjne\t%s_pf\n\tmov\tr9d, 3\n\tjmp\t%s_pfs\n%s_pf:\n\tmov\tr9, [rsp+8160]\n%s_pfs:\n", l, l, l, l, l);
        o.appendFormat("\tadd\trsp, 8192\n%s_pv:\n\tcmp\tr9d, 1\n\tjne\t%s_pw\n\tsub\trsp, 8192\n\tmov\t[rsp+8160], r9\n\tcall\t%s_gen\n\txor\tecx, ecx\n%s_pvi:\n\tlea\trax, [rsp + rcx*4 + 8]\n\tvxorps\tzmm0, zmm0, zmm0\n\txor\tedx, edx\n", l, l, l, l);
        o.appendFormat("%s_pvk:\n\tvpbroadcastd\tzmm1, dword ptr [rax + rdx*2]\n\tmov\tr8, rdx\n\tshl\tr8, 5\n\tvdpbf16ps\tzmm0, zmm1, zmmword ptr [rsp + r8 + 1032]\n\tadd\trdx, 2\n\tcmp\trdx, 32\n\tjb\t%s_pvk\n\tvmovups\tzmmword ptr [rsp + rcx*4 + 2056], zmm0\n\tadd\trcx, 16\n\tcmp\trcx, 256\n\tjb\t%s_pvi\n", l, l, l);
        o.appendFormat("\tcall\t%s_chk\n\tmov\tr9, [rsp+8160]\n\tje\t%s_pvo\n\tmov\tr9d, 2\n%s_pvo:\n\tadd\trsp, 8192\n%s_pw:\n\tsub\trsp, 32\n\tmov\t[rsp], r9\n\tmov\t[rsp+8], r10\n\tmov\t[rsp+16], r11\n\tmov\t[rsp+24], rdi\n", l, l, l, l);
        o.appendFormat("\tlea\trdi, [rip + %s_ek]\n\tcall\tgetenv\n\tmov\tr9, [rsp]\n\ttest\trax, rax\n\tjz\t%s_en\n\tcmp\tbyte ptr [rax], 118\n\tjne\t%s_e2\n\tcmp\tr9d, 2\n\tje\t%s_en\n\tmov\tr9d, 1\n\tjmp\t%s_en\n%s_e2:\n", l, l, l, l, l, l);
        o.appendFormat("\tcmp\tbyte ptr [rax], 101\n\tjne\t%s_en\n\tmov\tr9d, 2\n%s_en:\n\tmov\t[rsp], r9\n\tlea\trdi, [rip + %s_nk]\n\tcall\tgetenv\n\ttest\trax, rax\n\tjz\t%s_nn\n\tmov\tr9, [rsp]\n\tlea\trsi, [rip + %s_n2]\n\tmov\tedx, 23\n", l, l, l, l, l);
        o.appendFormat("\tcmp\tr9d, 1\n\tjne\t%s_nv\n\tlea\trsi, [rip + %s_n1]\n\tmov\tedx, 22\n%s_nv:\n\tcmp\tr9d, 3\n\tjne\t%s_nw\n\tlea\trsi, [rip + %s_n3]\n\tmov\tedx, 21\n%s_nw:\n\tmov\tedi, 2\n\tmov\teax, 1\n", l, l, l, l, l, l);
        o.appendFormat("\tsyscall\n%s_nn:\n\tmov\tr9, [rsp]\n\tmov\tr10, [rsp+8]\n\tmov\tr11, [rsp+16]\n\tmov\trdi, [rsp+24]\n\tadd\trsp, 32\n\tmov\teax, r9d\n\tmov\tbyte ptr [rip + %s_vs], al\n%s_vk0:\n\tcmp\teax, 3\n\tje\t%s_an\n", l, l, l, l);
        o.appendFormat("\tcmp\teax, 1\n\tje\t%s_vn\n%s_x:\n\tsub\trsp, 69760\n\tmov\t[rsp+32], rdi\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+69760]\n\tmov\t[rsp+48], rax\n\tmov\tqword ptr [rsp+56], 0\n\tlea\trax, [rip + %s_xe]\n\tmov\t[rsp+64], rax\n\tjmp\t%s_eg\n", l, l, l, l);
        o.appendFormat("%s_xe:\n\tadd\trsp, 69760\n\tjmp\t%s_fin\n%s_eg:\n\tmov\trax, [rsp+56]\n\tmov\t[rsp], rax\n\ttest\trbp, rbp\n\tjz\t%s_fs\n%s_fj:\n\tmov\trcx, [rsp]\n\tlea\trax, [rcx+16]\n\tcmp\trax, rbx\n", l, l, l, l, l);
        o.appendFormat("\tja\t%s_fs\n\tmov\tqword ptr [rsp+8], 0\n%s_fb:\n\tmov\trax, [rsp+8]\n\tcmp\trax, rbp\n\tjae\t%s_fbd\n\tlea\trdx, [rax+256]\n\tcmp\trdx, rbp\n\tjbe\t%s_fc\n\tmov\trdx, rbp\n%s_fc:\n\tmov\t[rsp+16], rdx\n", l, l, l, l, l);
        o.appendFormat("\tmov\trcx, [rsp]\n\tmov\tr9, rax\n\timul\tr9, r11\n\tadd\tr9, r13\n\tlea\tr9, [r9 + rcx*2]\n\tlea\tr8, [rsp+128]\n%s_fp:\n\tcmp\trax, rdx\n\tjae\t%s_fpd\n\tvpmovzxwd\tzmm2, ymmword ptr [r9]\n\tvpslld\tzmm2, zmm2, 16\n\tvmovups\tzmmword ptr [r8], zmm2\n", l, l);
        o.appendFormat("\tadd\tr9, r11\n\tadd\tr8, 64\n\tinc\trax\n\tjmp\t%s_fp\n%s_fpd:\n\tmov\tr15, [rsp+40]\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\trsi, r12\n\tmov\trax, [rsp+8]\n\tlea\trsi, [rsi + rax*2]\n\tmov\tr8, r15\n", l, l);
        o.appendFormat("\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp]\n\tlea\tr8, [r8 + rax*4]\n%s_fr:\n\tcmp\tr15, [rsp+48]\n\tjae\t%s_frd\n\tcmp\tqword ptr [rsp+8], 0\n\tjne\t%s_fl\n\tvxorps\tzmm0, zmm0, zmm0\n\tjmp\t%s_fz\n%s_fl:\n", l, l, l, l, l);
        o.appendFormat("\tvmovups\tzmm0, zmmword ptr [r8]\n%s_fz:\n\tlea\tr9, [rsp+128]\n\tmov\trdx, [rsp+8]\n\tmov\trax, rsi\n%s_fk:\n\tcmp\trdx, [rsp+16]\n\tjae\t%s_fke\n\tmovzx\tecx, word ptr [rax]\n\tshl\tecx, 16\n\tvmovd\txmm1, ecx\n\tvbroadcastss\tzmm1, xmm1\n", l, l, l);
        o.appendFormat("\tvmulps\tzmm1, zmm1, zmmword ptr [r9]\n\tvaddps\tzmm0, zmm0, zmm1\n\tadd\tr9, 64\n\tadd\trax, 2\n\tinc\trdx\n\tjmp\t%s_fk\n%s_fke:\n\tvmovups\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%s_fr\n", l, l, l);
        o.appendFormat("%s_frd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+8], rax\n\tjmp\t%s_fb\n%s_fbd:\n\tadd\tqword ptr [rsp], 16\n\tjmp\t%s_fj\n%s_fs:\n\tmov\t[rsp+72], r12\n\tmov\tr15, [rsp+40]\n\tmov\tr8, r15\n\timul\tr8, [rsp+32]\n", l, l, l, l, l);
        o.appendFormat("\tadd\tr8, r14\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\tr12, rsi\n%s_er:\n\tcmp\tr15, [rsp+48]\n\tjae\t%s_ed\n\tmov\trcx, [rsp]\n%s_es:\n\tcmp\trcx, rbx\n\tjae\t%s_esd\n\tvxorps\txmm0, xmm0, xmm0\n", l, l, l, l);
        o.appendFormat("\txor\tedx, edx\n\tlea\tr9, [r13 + rcx*2]\n%s_esk:\n\tcmp\trdx, rbp\n\tjae\t%s_ese\n\tmovzx\tesi, word ptr [r12 + rdx*2]\n\tshl\tesi, 16\n\tvmovd\txmm1, esi\n\tmovzx\tesi, word ptr [r9]\n\tshl\tesi, 16\n\tvmovd\txmm2, esi\n\tvmulss\txmm1, xmm1, xmm2\n", l, l);
        o.appendFormat("\tvaddss\txmm0, xmm0, xmm1\n\tadd\tr9, r11\n\tinc\trdx\n\tjmp\t%s_esk\n%s_ese:\n\tvmovss\tdword ptr [r8 + rcx*4], xmm0\n\tinc\trcx\n\tjmp\t%s_es\n%s_esd:\n\tadd\tr12, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n", l, l, l, l);
        o.appendFormat("\tjmp\t%s_er\n%s_ed:\n\tmov\tr12, [rsp+72]\n\tjmp\tqword ptr [rsp+64]\n%s_vn:\n\tsub\trsp, 69760\n\tmov\t[rsp+32], rdi\n\tmov\trax, [rsp+69760]\n\tmov\t[rsp+80], rax\n\tmov\trax, rbx\n\tand\trax, -16\n\tmov\t[rsp+96], rax\n", l, l, l);
        o.appendFormat("\tmov\trax, rbp\n\tand\trax, -2\n\tmov\t[rsp+24], rax\n\tmov\tqword ptr [rsp+104], 0\n%s_vj:\n\tmov\trax, [rsp+104]\n\tcmp\trax, [rsp+96]\n\tjae\t%s_vjd\n\tmov\tqword ptr [rsp+112], 0\n%s_vb:\n\tmov\trax, [rsp+112]\n\tcmp\trax, [rsp+24]\n", l, l, l);
        o.appendFormat("\tjae\t%s_vt\n\tlea\trdx, [rax+512]\n\tcmp\trdx, [rsp+24]\n\tjbe\t%s_vc\n\tmov\trdx, [rsp+24]\n%s_vc:\n\tmov\t[rsp+16], rdx\n\tmov\tr8, rax\n\timul\tr8, r11\n\tadd\tr8, r13\n\tmov\trcx, [rsp+104]\n\tlea\tr8, [r8 + rcx*2]\n", l, l, l);
        o.appendFormat("\tlea\tr9, [rsp+128]\n%s_vp:\n\tcmp\trax, rdx\n\tjae\t%s_vq\n\tvmovdqu\txmm0, xmmword ptr [r8]\n\tvmovdqu\txmm1, xmmword ptr [r8 + r11]\n\tvmovdqu\txmm2, xmmword ptr [r8+16]\n\tvmovdqu\txmm3, xmmword ptr [r8 + r11 + 16]\n\tvpunpcklwd\txmm4, xmm0, xmm1\n\tvpunpckhwd\txmm5, xmm0, xmm1\n\tvpunpcklwd\txmm6, xmm2, xmm3\n\tvpunpckhwd\txmm7, xmm2, xmm3\n", l, l);
        o.appendFormat("\tvmovdqu\txmmword ptr [r9], xmm4\n\tvmovdqu\txmmword ptr [r9+16], xmm5\n\tvmovdqu\txmmword ptr [r9+32], xmm6\n\tvmovdqu\txmmword ptr [r9+48], xmm7\n\tlea\tr8, [r8 + r11*2]\n\tadd\tr9, 64\n\tadd\trax, 2\n\tjmp\t%s_vp\n%s_vq:\n\txor\tr15d, r15d\n\tmov\trax, [rsp+104]\n\tlea\tr8, [r14 + rax*4]\n", l, l);
        o.appendFormat("\tmov\trax, [rsp+112]\n\tlea\trsi, [r12 + rax*2]\n%s_v4:\n\tlea\trax, [r15+4]\n\tcmp\trax, [rsp+80]\n\tja\t%s_vr\n\tcmp\tqword ptr [rsp+112], 0\n\tjne\t%s_v4l\n\tvxorps\tzmm0, zmm0, zmm0\n\tvxorps\tzmm3, zmm3, zmm3\n\tvxorps\tzmm4, zmm4, zmm4\n\tvxorps\tzmm5, zmm5, zmm5\n", l, l, l);
        o.appendFormat("\tjmp\t%s_v4z\n%s_v4l:\n\tmov\trax, [rsp+32]\n\tvmovups\tzmm0, zmmword ptr [r8]\n\tvmovups\tzmm3, zmmword ptr [r8 + rax]\n\tlea\trdi, [r8 + rax*2]\n\tvmovups\tzmm4, zmmword ptr [rdi]\n\tvmovups\tzmm5, zmmword ptr [rdi + rax]\n%s_v4z:\n\tlea\tr9, [rsp+128]\n\tmov\trcx, [rsp+112]\n\tmov\trdx, rsi\n", l, l, l);
        o.appendFormat("\tlea\trdi, [rsi + r10*2]\n%s_k4:\n\tcmp\trcx, [rsp+16]\n\tjae\t%s_k4e\n\tvmovups\tzmm2, zmmword ptr [r9]\n\tvpbroadcastd\tzmm1, dword ptr [rdx]\n\tvdpbf16ps\tzmm0, zmm1, zmm2\n\tvpbroadcastd\tzmm1, dword ptr [rdx + r10]\n\tvdpbf16ps\tzmm3, zmm1, zmm2\n\tvpbroadcastd\tzmm1, dword ptr [rdi]\n\tvdpbf16ps\tzmm4, zmm1, zmm2\n\tvpbroadcastd\tzmm1, dword ptr [rdi + r10]\n", l, l);
        o.appendFormat("\tvdpbf16ps\tzmm5, zmm1, zmm2\n\tadd\tr9, 64\n\tadd\trdx, 4\n\tadd\trdi, 4\n\tadd\trcx, 2\n\tjmp\t%s_k4\n%s_k4e:\n\tmov\trax, [rsp+32]\n\tvmovups\tzmmword ptr [r8], zmm0\n\tvmovups\tzmmword ptr [r8 + rax], zmm3\n\tlea\trdi, [r8 + rax*2]\n\tvmovups\tzmmword ptr [rdi], zmm4\n", l, l);
        o.appendFormat("\tvmovups\tzmmword ptr [rdi + rax], zmm5\n\tlea\trsi, [rsi + r10*4]\n\tlea\tr8, [r8 + rax*4]\n\tadd\tr15, 4\n\tjmp\t%s_v4\n%s_vr:\n\tcmp\tr15, [rsp+80]\n\tjae\t%s_vrd\n\tcmp\tqword ptr [rsp+112], 0\n\tjne\t%s_vl\n\tvxorps\tzmm0, zmm0, zmm0\n\tjmp\t%s_vz\n", l, l, l, l, l);
        o.appendFormat("%s_vl:\n\tvmovups\tzmm0, zmmword ptr [r8]\n%s_vz:\n\tlea\tr9, [rsp+128]\n\tmov\trcx, [rsp+112]\n\tmov\trdx, rsi\n%s_vk:\n\tcmp\trcx, [rsp+16]\n\tjae\t%s_vkd\n\tvpbroadcastd\tzmm1, dword ptr [rdx]\n\tvdpbf16ps\tzmm0, zmm1, zmmword ptr [r9]\n\tadd\tr9, 64\n", l, l, l, l);
        o.appendFormat("\tadd\trdx, 4\n\tadd\trcx, 2\n\tjmp\t%s_vk\n%s_vkd:\n\tvmovups\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%s_vr\n%s_vrd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+112], rax\n", l, l, l, l);
        o.appendFormat("\tjmp\t%s_vb\n%s_vt:\n\tcmp\tqword ptr [rsp+24], rbp\n\tjae\t%s_vtd\n\txor\tr15d, r15d\n\tmov\trax, [rsp+104]\n\tlea\tr8, [r14 + rax*4]\n\tmov\trsi, r12\n\tmov\tr9, rbp\n\tdec\tr9\n\timul\tr9, r11\n\tadd\tr9, r13\n", l, l, l);
        o.appendFormat("\tlea\tr9, [r9 + rax*2]\n%s_vtr:\n\tcmp\tr15, [rsp+80]\n\tjae\t%s_vtd\n\tcmp\tqword ptr [rsp+24], 0\n\tjne\t%s_vtl\n\tvxorps\tzmm0, zmm0, zmm0\n\tjmp\t%s_vtz\n%s_vtl:\n\tvmovups\tzmm0, zmmword ptr [r8]\n%s_vtz:\n\tmovzx\teax, word ptr [rsi + rbp*2 - 2]\n", l, l, l, l, l, l);
        o.appendFormat("\tshl\teax, 16\n\tvmovd\txmm1, eax\n\tvbroadcastss\tzmm1, xmm1\n\tvpmovzxwd\tzmm2, ymmword ptr [r9]\n\tvpslld\tzmm2, zmm2, 16\n\tvmulps\tzmm2, zmm2, zmm1\n\tvaddps\tzmm0, zmm0, zmm2\n\tvmovups\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%s_vtr\n", l);
        o.appendFormat("%s_vtd:\n\tadd\tqword ptr [rsp+104], 16\n\tjmp\t%s_vj\n%s_vjd:\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+80]\n\tmov\t[rsp+48], rax\n\tmov\trax, [rsp+96]\n\tmov\t[rsp+56], rax\n\tlea\trax, [rip + %s_xe]\n\tmov\t[rsp+64], rax\n\tjmp\t%s_eg\n", l, l, l, l, l);
        o.appendFormat("%s_an:\n\tsub\trsp, 69760\n\tmov\t[rsp+32], rdi\n\tmov\trax, [rsp+69760]\n\tmov\t[rsp+80], rax\n\tand\trax, -32\n\tmov\t[rsp+88], rax\n\tmov\trax, rbx\n\tand\trax, -32\n\tmov\t[rsp+96], rax\n\tldtilecfg\t[rip + %s_tc]\n\tmov\tqword ptr [rsp+104], 0\n", l, l);
        o.appendFormat("%s_aj:\n\tmov\trax, [rsp+104]\n\tcmp\trax, [rsp+96]\n\tjae\t%s_ajd\n\tmov\tqword ptr [rsp+112], 0\n%s_ak:\n\tmov\trax, [rsp+112]\n\tcmp\trax, rbp\n\tjae\t%s_akd\n\tmov\trdx, rbp\n\tsub\trdx, rax\n\tcmp\trdx, 512\n", l, l, l, l);
        o.appendFormat("\tjbe\t%s_ak1\n\tmov\tedx, 512\n%s_ak1:\n\tmov\t[rsp+120], rdx\n\tlea\trcx, [rdx+31]\n\tand\trcx, -32\n\tmov\t[rsp], rcx\n\txor\tr9d, r9d\n%s_ab:\n\tcmp\tr9, [rsp]\n\tjae\t%s_abd\n\tmov\trax, r9\n", l, l, l, l);
        o.appendCString("\tshr\trax, 5\n\tshl\trax, 11\n\tmov\trdx, r9\n\tand\trdx, 31\n\tshl\trdx, 5\n\tadd\trax, rdx\n\tlea\tr8, [rsp + rax + 36992]\n\tmov\trcx, r9\n\tadd\trcx, [rsp+112]\n\tmov\trsi, rcx\n\timul\trsi, r11\n\tadd\trsi, r13\n");
        o.appendFormat("\tmov\trax, [rsp+104]\n\tlea\trsi, [rsi + rax*2]\n\tvpxor\txmm0, xmm0, xmm0\n\tvpxor\txmm1, xmm1, xmm1\n\tvpxor\txmm2, xmm2, xmm2\n\tvpxor\txmm3, xmm3, xmm3\n\tvpxor\txmm8, xmm8, xmm8\n\tvpxor\txmm9, xmm9, xmm9\n\tvpxor\txmm10, xmm10, xmm10\n\tvpxor\txmm11, xmm11, xmm11\n\tcmp\trcx, rbp\n\tjae\t%s_ab2\n", l);
        o.appendFormat("\tvmovdqu\txmm0, xmmword ptr [rsi]\n\tvmovdqu\txmm1, xmmword ptr [rsi+16]\n\tvmovdqu\txmm2, xmmword ptr [rsi+32]\n\tvmovdqu\txmm3, xmmword ptr [rsi+48]\n\tinc\trcx\n\tadd\trsi, r11\n\tcmp\trcx, rbp\n\tjae\t%s_ab2\n\tvmovdqu\txmm8, xmmword ptr [rsi]\n\tvmovdqu\txmm9, xmmword ptr [rsi+16]\n\tvmovdqu\txmm10, xmmword ptr [rsi+32]\n\tvmovdqu\txmm11, xmmword ptr [rsi+48]\n", l);
        o.appendFormat("%s_ab2:\n\tvpunpcklwd\txmm4, xmm0, xmm8\n\tvpunpckhwd\txmm5, xmm0, xmm8\n\tvpunpcklwd\txmm6, xmm1, xmm9\n\tvpunpckhwd\txmm7, xmm1, xmm9\n\tvmovdqu\txmmword ptr [r8], xmm4\n\tvmovdqu\txmmword ptr [r8+16], xmm5\n\tvmovdqu\txmmword ptr [r8+32], xmm6\n\tvmovdqu\txmmword ptr [r8+48], xmm7\n\tvpunpcklwd\txmm4, xmm2, xmm10\n\tvpunpckhwd\txmm5, xmm2, xmm10\n\tvpunpcklwd\txmm6, xmm3, xmm11\n", l);
        o.appendFormat("\tvpunpckhwd\txmm7, xmm3, xmm11\n\tvmovdqu\txmmword ptr [r8+1024], xmm4\n\tvmovdqu\txmmword ptr [r8+1040], xmm5\n\tvmovdqu\txmmword ptr [r8+1056], xmm6\n\tvmovdqu\txmmword ptr [r8+1072], xmm7\n\tadd\tr9, 2\n\tjmp\t%s_ab\n%s_abd:\n\txor\tr15d, r15d\n%s_ai:\n\tcmp\tr15, [rsp+88]\n\tjae\t%s_aid\n", l, l, l, l);
        o.appendFormat("\txor\tr8d, r8d\n%s_aa:\n\tcmp\tr8, 32\n\tjae\t%s_aad\n\tlea\trsi, [r15 + r8]\n\timul\trsi, r10\n\tadd\trsi, r12\n\tmov\trax, [rsp+112]\n\tlea\trsi, [rsi + rax*2]\n\tmov\trdi, r8\n\tshl\trdi, 10\n\tlea\trdi, [rsp + rdi + 4224]\n", l, l);
        o.appendFormat("\tmov\trcx, [rsp+120]\n\tadd\trcx, rcx\n\trep movsb\n\tmov\trcx, [rsp]\n\tsub\trcx, [rsp+120]\n\tadd\trcx, rcx\n\txor\teax, eax\n\trep stosb\n\tinc\tr8\n\tjmp\t%s_aa\n%s_aad:\n\tmov\tr8, r15\n", l, l);
        o.appendFormat("\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp+104]\n\tlea\tr8, [r8 + rax*4]\n\tmov\trcx, [rsp+32]\n\tmov\trdx, rcx\n\tshl\trdx, 4\n\tadd\trdx, r8\n\tcmp\tqword ptr [rsp+112], 0\n\tjne\t%s_acl\n\ttilezero\ttmm0\n\ttilezero\ttmm1\n", l);
        o.appendFormat("\ttilezero\ttmm2\n\ttilezero\ttmm3\n\tjmp\t%s_acz\n%s_acl:\n\ttileloadd\ttmm0, [r8 + rcx]\n\ttileloadd\ttmm1, [r8 + rcx + 64]\n\ttileloadd\ttmm2, [rdx + rcx]\n\ttileloadd\ttmm3, [rdx + rcx + 64]\n%s_acz:\n\tlea\trax, [rsp+4224]\n\tlea\trsi, [rsp+36992]\n\tmov\tr9d, 1024\n", l, l, l);
        o.appendFormat("\tmov\tedi, 64\n\txor\tecx, ecx\n%s_at:\n\tcmp\trcx, [rsp]\n\tjae\t%s_atd\n\ttileloadd\ttmm4, [rax + r9]\n\ttileloadd\ttmm5, [rax + r9 + 16384]\n\ttileloadd\ttmm6, [rsi + rdi]\n\ttileloadd\ttmm7, [rsi + rdi + 1024]\n\ttdpbf16ps\ttmm0, tmm4, tmm6\n\ttdpbf16ps\ttmm1, tmm4, tmm7\n\ttdpbf16ps\ttmm2, tmm5, tmm6\n", l, l);
        o.appendFormat("\ttdpbf16ps\ttmm3, tmm5, tmm7\n\tadd\trax, 64\n\tadd\trsi, 2048\n\tadd\trcx, 32\n\tjmp\t%s_at\n%s_atd:\n\tmov\trcx, [rsp+32]\n\ttilestored\t[r8 + rcx], tmm0\n\ttilestored\t[r8 + rcx + 64], tmm1\n\ttilestored\t[rdx + rcx], tmm2\n\ttilestored\t[rdx + rcx + 64], tmm3\n\tadd\tr15, 32\n", l, l);
        o.appendFormat("\tjmp\t%s_ai\n%s_aid:\n\tadd\tqword ptr [rsp+112], 512\n\tjmp\t%s_ak\n%s_akd:\n\tadd\tqword ptr [rsp+104], 32\n\tjmp\t%s_aj\n%s_ajd:\n\ttilerelease\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+88]\n\tmov\t[rsp+48], rax\n", l, l, l, l, l, l);
        o.appendFormat("\tmov\trax, [rsp+96]\n\tmov\t[rsp+56], rax\n\tlea\trax, [rip + %s_ae1]\n\tmov\t[rsp+64], rax\n\tjmp\t%s_eg\n%s_ae1:\n\tmov\trax, [rsp+88]\n\tmov\t[rsp+40], rax\n\tmov\trax, [rsp+80]\n\tmov\t[rsp+48], rax\n\tmov\tqword ptr [rsp+56], 0\n\tlea\trax, [rip + %s_xe]\n", l, l, l, l);
        o.appendFormat("\tmov\t[rsp+64], rax\n\tjmp\t%s_eg\n%s_fin:\n\tpop\tr15\n\tvzeroupper\n%s_one:\n\tmov\teax, 1\n\tjmp\t%s_ret\n%s_zero:\n\txor\teax, eax\n%s_ret:\n\tpop\tr15\n", l, l, l, l, l, l);
        o.appendFormat("\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n\tret\n%s_gen:\n\tmov\teax, 2026\n\txor\tecx, ecx\n%s_g1:\n\timul\teax, eax, 1103515245\n\tadd\teax, 12345\n", l, l);
        o.appendFormat("\tmov\tedx, eax\n\tshr\tedx, 16\n\tand\tedx, 7\n\tsub\tedx, 4\n\tmov\t[rsp + rcx + 3088], dl\n\tcvtsi2ss\txmm0, edx\n\tmovd\tedx, xmm0\n\tshr\tedx, 16\n\tmov\t[rsp + rcx*2 + 16], dx\n\tinc\trcx\n\tcmp\trcx, 1024\n\tjb\t%s_g1\n", l);
        o.appendFormat("\tret\n%s_chk:\n\txor\tesi, esi\n%s_c1:\n\txor\tecx, ecx\n%s_c2:\n\txor\teax, eax\n\txor\tedx, edx\n%s_c3:\n\tmov\tr9, rdx\n\tshr\tr9, 1\n\tshl\tr9, 5\n", l, l, l, l);
        o.appendCString("\tlea\tr9, [r9 + rcx*2]\n\tmov\tr8, rdx\n\tand\tr8, 1\n\tadd\tr9, r8\n\tmovsx\tr9d, byte ptr [rsp + r9 + 3600]\n\tmov\tr8, rsi\n\tshl\tr8, 5\n\tadd\tr8, rdx\n\tmovsx\tr8d, byte ptr [rsp + r8 + 3088]\n\timul\tr8d, r9d\n\tadd\teax, r8d\n\tinc\trdx\n");
        o.appendFormat("\tcmp\trdx, 32\n\tjb\t%s_c3\n\tcvtsi2ss\txmm0, eax\n\tmovd\teax, xmm0\n\tmov\tr8, rsi\n\tshl\tr8, 4\n\tadd\tr8, rcx\n\tcmp\teax, [rsp + r8*4 + 2064]\n\tjne\t%s_cf\n\tinc\trcx\n\tcmp\trcx, 16\n\tjb\t%s_c2\n", l, l, l);
        o.appendFormat("\tinc\trsi\n\tcmp\trsi, 16\n\tjb\t%s_c1\n\txor\teax, eax\n\ttest\teax, eax\n\tret\n%s_cf:\n\tmov\teax, 1\n\ttest\teax, eax\n\tret\n", l, l);
        o.appendFormat("\t.data\n%s_vs:\n\t.byte\t0\n\t.p2align 6\n%s_tc:\n\t.byte\t1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0\n\t.byte\t64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0\n\t.byte\t0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0\n\t.byte\t16, 16, 16, 16, 16, 16, 16, 16, 0, 0, 0, 0, 0, 0, 0, 0\n%s_ek:\n\t.asciz\t\"XC_MATMUL_KERNEL\"\n%s_nk:\n\t.asciz\t\"XC_MATMUL_NOTE\"\n%s_n1:\n\t.ascii\t\"xc: bf16 matmul: vnni\"\n\t.byte\t10\n%s_n2:\n\t.ascii\t\"xc: bf16 matmul: exact\"\n\t.byte\t10\n%s_n3:\n\t.ascii\t\"xc: bf16 matmul: amx\"\n\t.byte\t10\n\t.text\n", l, l, l, l, l, l, l);
        return o;
        }

    // The int8 matrix kernel (#154): C[i,j] = sum over k of A[i,k] * B[k,j],
    // A's and B's elements bytes (sa/sb: signed, else unsigned), C's i32, the
    // sum wrapping as the loop's does, so any order gives the loop's answer.
    // The contract and the checks are x86GemmKernel's (1: done; 0: the loop
    // runs, on an index that does not fit in 32 bits or C overlapping A or B),
    // with no NaN scan. Each row of C: 8 (avx2) or 16 (avx512) columns at a
    // time, A's byte broadcast and B's row widened (vpmov{s,z}xbd), multiplied
    // and added; the other columns, and every one at the base tier, one at a
    // time. The VNNI and AMX tiers come later.
    String* x86Gemm8Kernel(bool sa, bool sb, String* tier, String* sym)
        {
        bool v512 = tier.equals(String.withCString("avx512"));
        bool v256 = tier.equals(String.withCString("avx2"));
        bool vex = v512 || v256;
        u8* R = v512 ? "zmm" : "ymm";
        i32 vl = v512 ? (i32)16 : (i32)8;
        String* L = String.withCString(".Lxg_");
        for (u32 i = (u32)0; i < sym.byteLength(); i = i + (u32)1)
            L.appendByte(sym.byteAt(i) == (u8)'$' ? (u8)'_' : sym.byteAt(i));
        u8* l = L.cString();
        u8* xa = sa ? "movsx" : "movzx";
        u8* xb = sb ? "movsx" : "movzx";
        u8* td = sa ? (sb ? "tdpbssd" : "tdpbsud") : (sb ? "tdpbusd" : "tdpbuud");
        String* o = new String();
        o.appendFormat("\t.text\n\t.p2align 4\n%s:\n", sym.cString());
        o.appendCString("\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n");
        o.appendCString("\tmov\tr12, rdi\n\tmov\tr13, rsi\n\tmov\tr14, rdx\n\tmov\tr15d, ecx\n\tmov\trbx, rcx\n\tshr\trbx, 32\n"
                        "\tmov\tebp, r8d\n\tmov\tr10d, r9d\n\tmov\tr11d, [rsp+56]\n\tmov\tedi, [rsp+64]\n");
        o.appendFormat("\ttest\tr15, r15\n\tjz\t%s_one\n\ttest\trbx, rbx\n\tjz\t%s_one\n", l, l);
        o.appendFormat("\tcmp\trdi, rbx\n\tjb\t%s_zero\n", l);
        o.appendCString("\tlea\trcx, [r15-1]\n\timul\trcx, rdi\n\tadd\trcx, rbx\n\tlea\trdx, [rcx-1]\n\tshr\trdx, 32\n");
        o.appendFormat("\tjnz\t%s_zero\n\tlea\trsi, [r14 + rcx*4]\n\ttest\trbp, rbp\n\tjz\t%s_go\n", l, l);
        o.appendCString("\tlea\trdx, [r15-1]\n\timul\trdx, r10\n\tadd\trdx, rbp\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n");
        o.appendFormat("\tjnz\t%s_zero\n\tadd\trdx, r12\n\tcmp\tr14, rdx\n\tjae\t%s_na\n\tcmp\tr12, rsi\n\tjb\t%s_zero\n%s_na:\n",
                       l, l, l, l);
        o.appendCString("\tlea\trdx, [rbp-1]\n\timul\trdx, r11\n\tadd\trdx, rbx\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n");
        o.appendFormat("\tjnz\t%s_zero\n\tadd\trdx, r13\n\tcmp\tr14, rdx\n\tjae\t%s_nb\n\tcmp\tr13, rsi\n\tjb\t%s_zero\n%s_nb:\n",
                       l, l, l, l);
        // r12 A's row, r14 C's row (stepping by lda and ldc bytes), r8 the
        // row, M on the stack; rcx the column, rdx k, r9 B at (k, column).
        o.appendFormat("%s_go:\n\tshl\trdi, 2\n\tpush\tr15\n", l);
        // The avx512 body's one-time choice (the byte at _vs: 1 VNNI, 2 the
        // widened multiply, 3 AMX): AMX where CPUID, XCR0 and the kernel allow
        // it and a self-test tile agrees with the sums one at a time; else
        // VNNI where CPUID.(7,0):ECX bit 11 says so. K = 0 takes the widened
        // multiply, which writes C's zeros.
        if (v512)
            {
            o.appendFormat("\ttest\trbp, rbp\n\tjz\t%s_w0\n\tmovzx\teax, byte ptr [rip + %s_vs]\n\ttest\teax, eax\n\tjnz\t%s_vk0\n\tmov\tr8, rbx\n\tmov\teax, 7\n\txor\tecx, ecx\n\tcpuid\n\tmov\trbx, r8\n\tmov\tr9d, 2\n\tbt\tecx, 11\n", l, l, l);
            o.appendFormat("\tjnc\t%s_p1\n\tmov\tr9d, 1\n%s_p1:\n\tbt\tedx, 24\n\tjnc\t%s_pw\n\tbt\tedx, 25\n\tjnc\t%s_pw\n\txor\tecx, ecx\n\txgetbv\n\tand\teax, 393216\n\tcmp\teax, 393216\n\tjne\t%s_pw\n", l, l, l, l, l);
            o.appendCString("\tsub\trsp, 4096\n\tmov\t[rsp+4080], r11\n\tmov\t[rsp+4072], rdi\n\tmov\t[rsp+4064], r9\n\tmov\teax, 158\n\tmov\tedi, 4131\n\tmov\tesi, 18\n\tsyscall\n\tmov\tr11, [rsp+4080]\n\tmov\trdi, [rsp+4072]\n\tmov\tr9, [rsp+4064]\n\ttest\trax, rax\n");
            o.appendFormat("\tjnz\t%s_pf\n\tmov\teax, 2026\n\txor\tecx, ecx\n%s_pg:\n\timul\teax, eax, 1103515245\n\tadd\teax, 12345\n\tmov\tedx, eax\n\tshr\tedx, 16\n\tmov\t[rsp + rcx], dl\n\tinc\trcx\n\tcmp\trcx, 2048\n\tjb\t%s_pg\n", l, l, l);
            o.appendFormat("\tldtilecfg\t[rip + %s_tc]\n\tmov\tr8d, 64\n\ttileloadd\ttmm4, [rsp + r8]\n\tlea\trax, [rsp+1024]\n\ttileloadd\ttmm6, [rax + r8]\n\ttilezero\ttmm0\n\t%s\ttmm0, tmm4, tmm6\n\tlea\trax, [rsp+2048]\n\ttilestored\t[rax + r8], tmm0\n\ttilerelease\n\txor\tr8d, r8d\n%s_pi:\n", l, td, l);
            o.appendFormat("\txor\tecx, ecx\n%s_pj:\n\txor\tesi, esi\n\txor\tedx, edx\n%s_pk:\n\tmov\trax, r8\n\tshl\trax, 6\n\tadd\trax, rdx\n\t%s\tr15d, byte ptr [rsp + rax]\n\tmov\trax, rdx\n\tshr\trax, 2\n\tshl\trax, 6\n", l, l, xa);
            o.appendFormat("\tpush\trcx\n\tshl\trcx, 2\n\tadd\trax, rcx\n\tpop\trcx\n\tmov\trdi, rdx\n\tand\trdi, 3\n\tadd\trax, rdi\n\t%s\teax, byte ptr [rsp + rax + 1024]\n\timul\teax, r15d\n\tadd\tesi, eax\n\tinc\trdx\n\tcmp\trdx, 64\n", xb);
            o.appendFormat("\tjb\t%s_pk\n\tmov\trax, r8\n\tshl\trax, 4\n\tadd\trax, rcx\n\tcmp\tesi, [rsp + rax*4 + 2048]\n\tjne\t%s_pf\n\tinc\trcx\n\tcmp\trcx, 16\n\tjb\t%s_pj\n\tinc\tr8\n\tcmp\tr8, 16\n\tjb\t%s_pi\n", l, l, l, l);
            o.appendFormat("\tmov\tr9d, 3\n%s_pf:\n\tmov\trdi, [rsp+4072]\n\tadd\trsp, 4096\n%s_pw:\n\tsub\trsp, 32\n\tmov\t[rsp], r9\n\tmov\t[rsp+8], r10\n\tmov\t[rsp+16], r11\n\tmov\t[rsp+24], rdi\n\tlea\trdi, [rip + %s_ek]\n\tcall\tgetenv\n", l, l, l);
            o.appendFormat("\tmov\tr9, [rsp]\n\ttest\trax, rax\n\tjz\t%s_en\n\tcmp\tbyte ptr [rax], 118\n\tjne\t%s_e2\n\tcmp\tr9d, 2\n\tje\t%s_en\n\tmov\tr9d, 1\n\tjmp\t%s_en\n%s_e2:\n\tcmp\tbyte ptr [rax], 119\n\tjne\t%s_en\n", l, l, l, l, l, l);
            o.appendFormat("\tmov\tr9d, 2\n%s_en:\n\tmov\t[rsp], r9\n\tlea\trdi, [rip + %s_nk]\n\tcall\tgetenv\n\ttest\trax, rax\n\tjz\t%s_nn\n\tmov\tr9, [rsp]\n\tlea\trsi, [rip + %s_n2]\n\tmov\tedx, 25\n\tcmp\tr9d, 1\n\tjne\t%s_nv\n", l, l, l, l, l);
            o.appendFormat("\tlea\trsi, [rip + %s_n1]\n\tmov\tedx, 22\n%s_nv:\n\tcmp\tr9d, 3\n\tjne\t%s_nw\n\tlea\trsi, [rip + %s_n3]\n\tmov\tedx, 21\n%s_nw:\n\tmov\tedi, 2\n\tmov\teax, 1\n\tsyscall\n%s_nn:\n", l, l, l, l, l, l);
            o.appendFormat("\tmov\tr9, [rsp]\n\tmov\tr10, [rsp+8]\n\tmov\tr11, [rsp+16]\n\tmov\trdi, [rsp+24]\n\tadd\trsp, 32\n\tmov\teax, r9d\n\tmov\tbyte ptr [rip + %s_vs], al\n%s_vk0:\n\tcmp\teax, 3\n\tje\t%s_an\n\tcmp\teax, 1\n\tje\t%s_vn\n", l, l, l, l);
            o.appendFormat("%s_w0:\n", l);
            }
        // B in packed stripes: each 8- or 16-column stripe, 256 k at a time,
        // widened to i32 in a buffer on the stack, and every row of C run
        // through it (C loaded after the first block). B read row by row
        // down a stripe fell off at n = 2048, where its rows are 2 KB apart
        // and land in a few cache sets. The columns after the last stripe go
        // row by row, from the first of them (on the stack).
        if (vex)
            {
            u8* mv = v512 ? "vmovdqu32" : "vmovdqu";
            i32 vb = vl * (i32)4;
            o.appendFormat("\ttest\trbp, rbp\n\tjz\t%s_jz\n\tsub\trsp, 16448\n\tmov\tqword ptr [rsp], 0\n%s_wj:\n\tmov\trcx, [rsp]\n"
                           "\tlea\trsi, [rcx+%d]\n\tcmp\trsi, rbx\n\tja\t%s_wj0\n\tmov\tqword ptr [rsp+8], 0\n", l, l, vl, l);
            o.appendFormat("%s_wb:\n\tmov\trax, [rsp+8]\n\tcmp\trax, rbp\n\tjae\t%s_wbd\n\tlea\trdx, [rax+256]\n\tcmp\trdx, rbp\n\tjbe\t%s_wc\n"
                           "\tmov\trdx, rbp\n%s_wc:\n\tmov\t[rsp+16], rdx\n\tmov\trcx, [rsp]\n\tmov\tr9, rax\n\timul\tr9, r11\n\tadd\tr9, r13\n"
                           "\tadd\tr9, rcx\n\tlea\tr8, [rsp+64]\n", l, l, l, l);
            o.appendFormat("%s_wp:\n\tcmp\trax, rdx\n\tjae\t%s_wpd\n\tvpmov%sxbd\t%s2, %s ptr [r9]\n\t%s\t%sword ptr [r8], %s2\n"
                           "\tadd\tr9, r11\n\tadd\tr8, %d\n\tinc\trax\n\tjmp\t%s_wp\n", l, l, sb ? "s" : "z", R,
                           v512 ? "xmmword" : "qword", mv, R, R, vb, l);
            o.appendFormat("%s_wpd:\n\txor\tr8d, r8d\n\tmov\tr15, [rsp+8]\n\tadd\tr15, r12\n\tmov\trsi, [rsp]\n\tlea\trsi, [r14 + rsi*4]\n"
                           "%s_wr:\n\tcmp\tr8, [rsp+16448]\n\tjae\t%s_wrd\n\tcmp\tqword ptr [rsp+8], 0\n\tjne\t%s_wl\n", l, l, l, l);
            o.appendFormat("\t%s\t%s0, %s0, %s0\n\tjmp\t%s_wz\n%s_wl:\n\t%s\t%s0, %sword ptr [rsi]\n", v512 ? "vpxord" : "vpxor", R, R, R, l, l, mv, R, R);
            o.appendFormat("%s_wz:\n\tlea\tr9, [rsp+64]\n\tmov\trdx, [rsp+8]\n\tmov\trax, r15\n%s_wk:\n\tcmp\trdx, [rsp+16]\n\tjae\t%s_wke\n"
                           "\t%s\tecx, byte ptr [rax]\n\tvmovd\txmm1, ecx\n\tvpbroadcastd\t%s1, xmm1\n", l, l, l, xa, R);
            o.appendFormat("\tvpmulld\t%s2, %s1, %sword ptr [r9]\n\tvpaddd\t%s0, %s0, %s2\n\tadd\tr9, %d\n\tinc\trax\n\tinc\trdx\n\tjmp\t%s_wk\n",
                           R, R, R, R, R, R, vb, l);
            o.appendFormat("%s_wke:\n\t%s\t%sword ptr [rsi], %s0\n\tadd\tr15, r10\n\tadd\trsi, rdi\n\tinc\tr8\n\tjmp\t%s_wr\n"
                           "%s_wrd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+8], rax\n\tjmp\t%s_wb\n%s_wbd:\n\tadd\tqword ptr [rsp], %d\n\tjmp\t%s_wj\n"
                           "%s_wj0:\n\tmov\trcx, [rsp]\n\tadd\trsp, 16448\n\tjmp\t%s_j1\n", l, mv, R, R, l, l, l, l, vl, l, l, l);
            }
        o.appendFormat("%s_jz:\n\txor\tecx, ecx\n%s_j1:\n\tpush\trcx\n\txor\tr8d, r8d\n%s_i:\n\tmov\trcx, [rsp]\n", l, l, l);
        o.appendFormat("%s_js:\n\tcmp\trcx, rbx\n\tjae\t%s_jd\n\txor\teax, eax\n\txor\tedx, edx\n\tlea\tr9, [r13 + rcx]\n", l, l);
        o.appendFormat("%s_ks:\n\tcmp\trdx, rbp\n\tjae\t%s_kse\n\t%s\tesi, byte ptr [r12 + rdx]\n\t%s\tr15d, byte ptr [r9]\n",
                       l, l, xa, xb);
        o.appendFormat("\timul\tesi, r15d\n\tadd\teax, esi\n\tadd\tr9, r11\n\tinc\trdx\n\tjmp\t%s_ks\n", l);
        o.appendFormat("%s_kse:\n\tmov\t[r14 + rcx*4], eax\n\tinc\trcx\n\tjmp\t%s_js\n", l, l);
        o.appendFormat("%s_jd:\n\tadd\tr12, r10\n\tadd\tr14, rdi\n\tinc\tr8\n\tcmp\tr8, [rsp+8]\n\tjb\t%s_i\n\tpop\trcx\n%s_fin:\n\tpop\tr15\n", l, l, l);
        if (vex)
            o.appendCString("\tvzeroupper\n");
        o.appendFormat("%s_one:\n\tmov\teax, 1\n\tjmp\t%s_ret\n%s_zero:\n\txor\teax, eax\n%s_ret:\n", l, l, l, l);
        o.appendCString("\tpop\tr15\n\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n\tret\n");
        if (!v512)
            return o;
        // The VNNI section. Per 16 columns of C and 256 k at a time: B's
        // block laid out in k quads on the stack ([k/4][16][4], a 4x16-byte
        // transpose), then each row's 16 sums take one vpdpbusd per quad of
        // A's broadcast bytes. vpdpbusd multiplies unsigned bytes by signed
        // ones: u8 x s8 directly, s8 x u8 with the operands swapped; s8 x s8
        // flips A's sign bit (A+128) and subtracts 128 times B's column sums;
        // u8 x u8 flips B's (B-128) and adds 128 times A's row sums, a second
        // vpdpbusd against bytes of 1. K's last k % 4 go by the widened
        // multiply, the columns past the last 16 one at a time. The section
        // covers rows [rsp+40] to [rsp+48] from column [rsp+56] and goes on
        // to the address at [rsp+64]; ldc is at [rsp+32], K rounded down to 4
        // at [rsp+24], B's quads at [rsp+128], M at [rsp+4224].
        o.appendFormat("%s_vn:\n\tsub\trsp, 4224\n\tmov\t[rsp+32], rdi\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+4224]\n\tmov\t[rsp+48], rax\n\tmov\tqword ptr [rsp+56], 0\n\tlea\trax, [rip + %s_ve]\n\tmov\t[rsp+64], rax\n%s_vg:\n\tmov\teax, 2155905152\n\tvmovd\txmm15, eax\n", l, l, l);
        o.appendFormat("\tvpbroadcastd\txmm15, xmm15\n\tvpbroadcastd\tzmm31, xmm15\n\tmov\teax, 16843009\n\tvmovd\txmm0, eax\n\tvpbroadcastd\tzmm30, xmm0\n\tmov\trax, rbp\n\tand\trax, -4\n\tmov\t[rsp+24], rax\n\tmov\trax, [rsp+56]\n\tmov\t[rsp], rax\n%s_vj:\n\tmov\trcx, [rsp]\n", l);
        o.appendFormat("\tlea\trax, [rcx+16]\n\tcmp\trax, rbx\n\tja\t%s_vs0\n\tmov\tqword ptr [rsp+8], 0\n%s_vb:\n\tmov\trax, [rsp+8]\n\tcmp\trax, [rsp+24]\n\tjae\t%s_vt\n\tlea\trdx, [rax+256]\n\tcmp\trdx, [rsp+24]\n\tjbe\t%s_vc\n\tmov\trdx, [rsp+24]\n", l, l, l, l);
        o.appendFormat("%s_vc:\n\tmov\t[rsp+16], rdx\n", l);
        if (sa && sb)
            o.appendCString("\tvpxord\tzmm29, zmm29, zmm29\n");
        o.appendFormat("\tmov\tr8, rax\n\timul\tr8, r11\n\tadd\tr8, r13\n\tadd\tr8, [rsp]\n\tlea\tr9, [rsp+128]\n%s_vp:\n\tcmp\trax, rdx\n\tjae\t%s_vq\n\tvmovdqu\txmm0, xmmword ptr [r8]\n\tvmovdqu\txmm1, xmmword ptr [r8 + r11]\n\tlea\trsi, [r8 + r11*2]\n\tvmovdqu\txmm2, xmmword ptr [rsi]\n", l, l);
        o.appendCString("\tvmovdqu\txmm3, xmmword ptr [rsi + r11]\n");
        if (sa && sb)
            o.appendCString("\tvpmovsxbd\tzmm4, xmm0\n\tvpaddd\tzmm29, zmm29, zmm4\n\tvpmovsxbd\tzmm4, xmm1\n\tvpaddd\tzmm29, zmm29, zmm4\n\tvpmovsxbd\tzmm4, xmm2\n\tvpaddd\tzmm29, zmm29, zmm4\n\tvpmovsxbd\tzmm4, xmm3\n\tvpaddd\tzmm29, zmm29, zmm4\n");
        if (!sa && !sb)
            o.appendCString("\tvpxor\txmm0, xmm0, xmm15\n\tvpxor\txmm1, xmm1, xmm15\n\tvpxor\txmm2, xmm2, xmm15\n\tvpxor\txmm3, xmm3, xmm15\n");
        o.appendCString("\tvpunpcklbw\txmm4, xmm0, xmm1\n\tvpunpckhbw\txmm5, xmm0, xmm1\n\tvpunpcklbw\txmm6, xmm2, xmm3\n\tvpunpckhbw\txmm7, xmm2, xmm3\n\tvpunpcklwd\txmm0, xmm4, xmm6\n\tvpunpckhwd\txmm1, xmm4, xmm6\n\tvpunpcklwd\txmm2, xmm5, xmm7\n\tvpunpckhwd\txmm3, xmm5, xmm7\n\tvmovdqu\txmmword ptr [r9], xmm0\n\tvmovdqu\txmmword ptr [r9+16], xmm1\n\tvmovdqu\txmmword ptr [r9+32], xmm2\n\tvmovdqu\txmmword ptr [r9+48], xmm3\n");
        o.appendFormat("\tlea\tr8, [r8 + r11*4]\n\tadd\tr9, 64\n\tadd\trax, 4\n\tjmp\t%s_vp\n%s_vq:\n", l, l);
        if (sa && sb)
            o.appendCString("\tvpslld\tzmm29, zmm29, 7\n");
        o.appendFormat("\tmov\tr15, [rsp+40]\n\tmov\tr8, r15\n\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp]\n\tlea\tr8, [r8 + rax*4]\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\trsi, r12\n\tadd\trsi, [rsp+8]\n%s_vr:\n\tcmp\tr15, [rsp+48]\n", l);
        o.appendFormat("\tjae\t%s_vrd\n\tcmp\tqword ptr [rsp+8], 0\n\tjne\t%s_vl\n\tvpxord\tzmm0, zmm0, zmm0\n\tjmp\t%s_vz\n%s_vl:\n\tvmovdqu32\tzmm0, zmmword ptr [r8]\n%s_vz:\n", l, l, l, l, l);
        if (!sa && !sb)
            o.appendCString("\tvpxord\tzmm1, zmm1, zmm1\n");
        o.appendFormat("\tlea\tr9, [rsp+128]\n\tmov\trcx, [rsp+8]\n\tmov\trdx, rsi\n%s_vk:\n\tcmp\trcx, [rsp+16]\n\tjae\t%s_vkd\n\tvpbroadcastd\tzmm2, dword ptr [rdx]\n", l, l);
        if (sa && sb)
            o.appendCString("\tvpxord\tzmm2, zmm2, zmm31\n\tvpdpbusd\tzmm0, zmm2, zmmword ptr [r9]\n");
        if (!sa && sb)
            o.appendCString("\tvpdpbusd\tzmm0, zmm2, zmmword ptr [r9]\n");
        if (sa && !sb)
            o.appendCString("\tvmovdqu32\tzmm3, zmmword ptr [r9]\n\tvpdpbusd\tzmm0, zmm3, zmm2\n");
        if (!sa && !sb)
            o.appendCString("\tvpdpbusd\tzmm0, zmm2, zmmword ptr [r9]\n\tvpdpbusd\tzmm1, zmm2, zmm30\n");
        o.appendFormat("\tadd\tr9, 64\n\tadd\trdx, 4\n\tadd\trcx, 4\n\tjmp\t%s_vk\n%s_vkd:\n", l, l);
        if (sa && sb)
            o.appendCString("\tvpsubd\tzmm0, zmm0, zmm29\n");
        if (!sa && !sb)
            o.appendCString("\tvpslld\tzmm1, zmm1, 7\n\tvpaddd\tzmm0, zmm0, zmm1\n");
        o.appendFormat("\tvmovdqu32\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%s_vr\n%s_vrd:\n\tmov\trax, [rsp+16]\n\tmov\t[rsp+8], rax\n\tjmp\t%s_vb\n%s_vt:\n\tmov\trax, [rsp+24]\n\tcmp\trax, rbp\n", l, l, l, l);
        o.appendFormat("\tjae\t%s_vtd\n\tmov\tr15, [rsp+40]\n\tmov\tr8, r15\n\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp]\n\tlea\tr8, [r8 + rax*4]\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\trsi, r12\n%s_vtr:\n\tcmp\tr15, [rsp+48]\n", l, l);
        o.appendFormat("\tjae\t%s_vtd\n\tcmp\tqword ptr [rsp+24], 0\n\tjne\t%s_vtl\n\tvpxord\tzmm0, zmm0, zmm0\n\tjmp\t%s_vtz\n%s_vtl:\n\tvmovdqu32\tzmm0, zmmword ptr [r8]\n%s_vtz:\n\tmov\trcx, [rsp+24]\n\tmov\tr9, rcx\n\timul\tr9, r11\n\tadd\tr9, r13\n", l, l, l, l, l);
        o.appendFormat("\tadd\tr9, [rsp]\n%s_vtk:\n\tcmp\trcx, rbp\n\tjae\t%s_vtkd\n\t%s\teax, byte ptr [rsi + rcx]\n\tvmovd\txmm1, eax\n\tvpbroadcastd\tzmm1, xmm1\n\tvpmov%sxbd\tzmm2, xmmword ptr [r9]\n\tvpmulld\tzmm2, zmm2, zmm1\n\tvpaddd\tzmm0, zmm0, zmm2\n\tadd\tr9, r11\n\tinc\trcx\n", l, l, xa, sb ? "s" : "z");
        o.appendFormat("\tjmp\t%s_vtk\n%s_vtkd:\n\tvmovdqu32\tzmmword ptr [r8], zmm0\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%s_vtr\n%s_vtd:\n\tadd\tqword ptr [rsp], 16\n\tjmp\t%s_vj\n%s_vs0:\n\tmov\t[rsp+72], r12\n", l, l, l, l, l, l);
        o.appendFormat("\tmov\tr15, [rsp+40]\n\tmov\tr8, r15\n\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trsi, r15\n\timul\trsi, r10\n\tadd\trsi, r12\n%s_vsr:\n\tcmp\tr15, [rsp+48]\n\tjae\t%s_vse\n\tmov\trcx, [rsp]\n%s_vsc:\n", l, l, l);
        o.appendFormat("\tcmp\trcx, rbx\n\tjae\t%s_vscd\n\txor\teax, eax\n\txor\tedx, edx\n\tlea\tr9, [r13 + rcx]\n%s_vsk:\n\tcmp\trdx, rbp\n\tjae\t%s_vske\n\t%s\tedi, byte ptr [rsi + rdx]\n\t%s\tr12d, byte ptr [r9]\n\timul\tedi, r12d\n\tadd\teax, edi\n", l, l, l, xa, xb);
        o.appendFormat("\tadd\tr9, r11\n\tinc\trdx\n\tjmp\t%s_vsk\n%s_vske:\n\tmov\t[r8 + rcx*4], eax\n\tinc\trcx\n\tjmp\t%s_vsc\n%s_vscd:\n\tadd\trsi, r10\n\tadd\tr8, [rsp+32]\n\tinc\tr15\n\tjmp\t%s_vsr\n", l, l, l, l, l);
        o.appendFormat("%s_vse:\n\tmov\tr12, [rsp+72]\n\tjmp\tqword ptr [rsp+64]\n%s_ve:\n\tadd\trsp, 4224\n\tjmp\t%s_fin\n", l, l, l);
        // The AMX section: 32x32 blocks of C as four 16x16 tiles, 1024 k at
        // a time (A's 32 rows and B's 32 columns packed with zeros past K, B
        // in k quads), then the rows and columns past the last 32 through the
        // VNNI section, given its ranges.
        o.appendFormat("%s_an:\n\tsub\trsp, 69760\n\tmov\t[rsp+32], rdi\n\tmov\trax, [rsp+69760]\n\tmov\t[rsp+80], rax\n\tand\trax, -32\n\tmov\t[rsp+88], rax\n\tmov\trax, rbx\n\tand\trax, -32\n\tmov\t[rsp+96], rax\n\tldtilecfg\t[rip + %s_tc]\n\tmov\tqword ptr [rsp+104], 0\n", l, l);
        o.appendFormat("%s_aj:\n\tmov\trax, [rsp+104]\n\tcmp\trax, [rsp+96]\n\tjae\t%s_ajd\n\tmov\tqword ptr [rsp+112], 0\n%s_ak:\n\tmov\trax, [rsp+112]\n\tcmp\trax, rbp\n\tjae\t%s_akd\n\tmov\trdx, rbp\n\tsub\trdx, rax\n\tcmp\trdx, 1024\n", l, l, l, l);
        o.appendFormat("\tjbe\t%s_ak1\n\tmov\tedx, 1024\n%s_ak1:\n\tmov\t[rsp+120], rdx\n\tlea\trcx, [rdx+63]\n\tand\trcx, -64\n\tmov\t[rsp], rcx\n\txor\tr9d, r9d\n%s_ab:\n\tcmp\tr9, [rsp]\n\tjae\t%s_abd\n\tmov\trax, r9\n", l, l, l, l);
        o.appendCString("\tshr\trax, 6\n\tshl\trax, 11\n\tmov\trdx, r9\n\tand\trdx, 63\n\tshl\trdx, 4\n\tadd\trax, rdx\n\tlea\tr8, [rsp + rax + 36992]\n\tmov\trcx, r9\n\tadd\trcx, [rsp+112]\n\tmov\trsi, rcx\n\timul\trsi, r11\n\tadd\trsi, r13\n");
        o.appendFormat("\tadd\trsi, [rsp+104]\n\tvpxor\txmm0, xmm0, xmm0\n\tvpxor\txmm1, xmm1, xmm1\n\tvpxor\txmm2, xmm2, xmm2\n\tvpxor\txmm3, xmm3, xmm3\n\tvpxor\txmm8, xmm8, xmm8\n\tvpxor\txmm9, xmm9, xmm9\n\tvpxor\txmm10, xmm10, xmm10\n\tvpxor\txmm11, xmm11, xmm11\n\tcmp\trcx, rbp\n\tjae\t%s_ab4\n\tvmovdqu\txmm0, xmmword ptr [rsi]\n", l);
        o.appendFormat("\tvmovdqu\txmm8, xmmword ptr [rsi+16]\n\tadd\trsi, r11\n\tinc\trcx\n\tcmp\trcx, rbp\n\tjae\t%s_ab4\n\tvmovdqu\txmm1, xmmword ptr [rsi]\n\tvmovdqu\txmm9, xmmword ptr [rsi+16]\n\tadd\trsi, r11\n\tinc\trcx\n\tcmp\trcx, rbp\n\tjae\t%s_ab4\n\tvmovdqu\txmm2, xmmword ptr [rsi]\n", l, l);
        o.appendFormat("\tvmovdqu\txmm10, xmmword ptr [rsi+16]\n\tadd\trsi, r11\n\tinc\trcx\n\tcmp\trcx, rbp\n\tjae\t%s_ab4\n\tvmovdqu\txmm3, xmmword ptr [rsi]\n\tvmovdqu\txmm11, xmmword ptr [rsi+16]\n%s_ab4:\n\tvpunpcklbw\txmm4, xmm0, xmm1\n\tvpunpckhbw\txmm5, xmm0, xmm1\n\tvpunpcklbw\txmm6, xmm2, xmm3\n\tvpunpckhbw\txmm7, xmm2, xmm3\n", l, l);
        o.appendCString("\tvpunpcklwd\txmm0, xmm4, xmm6\n\tvpunpckhwd\txmm1, xmm4, xmm6\n\tvpunpcklwd\txmm2, xmm5, xmm7\n\tvpunpckhwd\txmm3, xmm5, xmm7\n\tvmovdqu\txmmword ptr [r8], xmm0\n\tvmovdqu\txmmword ptr [r8+16], xmm1\n\tvmovdqu\txmmword ptr [r8+32], xmm2\n\tvmovdqu\txmmword ptr [r8+48], xmm3\n\tvpunpcklbw\txmm4, xmm8, xmm9\n\tvpunpckhbw\txmm5, xmm8, xmm9\n\tvpunpcklbw\txmm6, xmm10, xmm11\n\tvpunpckhbw\txmm7, xmm10, xmm11\n");
        o.appendFormat("\tvpunpcklwd\txmm0, xmm4, xmm6\n\tvpunpckhwd\txmm1, xmm4, xmm6\n\tvpunpcklwd\txmm2, xmm5, xmm7\n\tvpunpckhwd\txmm3, xmm5, xmm7\n\tvmovdqu\txmmword ptr [r8+1024], xmm0\n\tvmovdqu\txmmword ptr [r8+1040], xmm1\n\tvmovdqu\txmmword ptr [r8+1056], xmm2\n\tvmovdqu\txmmword ptr [r8+1072], xmm3\n\tadd\tr9, 4\n\tjmp\t%s_ab\n%s_abd:\n\txor\tr15d, r15d\n", l, l);
        o.appendFormat("%s_ai:\n\tcmp\tr15, [rsp+88]\n\tjae\t%s_aid\n\txor\tr8d, r8d\n%s_aa:\n\tcmp\tr8, 32\n\tjae\t%s_aad\n\tlea\trsi, [r15 + r8]\n\timul\trsi, r10\n\tadd\trsi, r12\n\tadd\trsi, [rsp+112]\n\tmov\trdi, r8\n", l, l, l, l);
        o.appendFormat("\tshl\trdi, 10\n\tlea\trdi, [rsp + rdi + 4224]\n\tmov\trcx, [rsp+120]\n\trep movsb\n\tmov\trcx, [rsp]\n\tsub\trcx, [rsp+120]\n\txor\teax, eax\n\trep stosb\n\tinc\tr8\n\tjmp\t%s_aa\n%s_aad:\n\tmov\tr8, r15\n", l, l);
        o.appendFormat("\timul\tr8, [rsp+32]\n\tadd\tr8, r14\n\tmov\trax, [rsp+104]\n\tlea\tr8, [r8 + rax*4]\n\tmov\trcx, [rsp+32]\n\tmov\trdx, rcx\n\tshl\trdx, 4\n\tadd\trdx, r8\n\tcmp\tqword ptr [rsp+112], 0\n\tjne\t%s_acl\n\ttilezero\ttmm0\n\ttilezero\ttmm1\n", l);
        o.appendFormat("\ttilezero\ttmm2\n\ttilezero\ttmm3\n\tjmp\t%s_acz\n%s_acl:\n\ttileloadd\ttmm0, [r8 + rcx]\n\ttileloadd\ttmm1, [r8 + rcx + 64]\n\ttileloadd\ttmm2, [rdx + rcx]\n\ttileloadd\ttmm3, [rdx + rcx + 64]\n%s_acz:\n\tlea\trax, [rsp+4224]\n\tlea\trsi, [rsp+36992]\n\tmov\tr9d, 1024\n", l, l, l);
        o.appendFormat("\tmov\tedi, 64\n\txor\tecx, ecx\n%s_at:\n\tcmp\trcx, [rsp]\n\tjae\t%s_atd\n\ttileloadd\ttmm4, [rax + r9]\n\ttileloadd\ttmm5, [rax + r9 + 16384]\n\ttileloadd\ttmm6, [rsi + rdi]\n\ttileloadd\ttmm7, [rsi + rdi + 1024]\n\t%s\ttmm0, tmm4, tmm6\n\t%s\ttmm1, tmm4, tmm7\n\t%s\ttmm2, tmm5, tmm6\n", l, l, td, td, td);
        o.appendFormat("\t%s\ttmm3, tmm5, tmm7\n\tadd\trax, 64\n\tadd\trsi, 2048\n\tadd\trcx, 64\n\tjmp\t%s_at\n%s_atd:\n\tmov\trcx, [rsp+32]\n\ttilestored\t[r8 + rcx], tmm0\n\ttilestored\t[r8 + rcx + 64], tmm1\n\ttilestored\t[rdx + rcx], tmm2\n\ttilestored\t[rdx + rcx + 64], tmm3\n\tadd\tr15, 32\n", td, l, l);
        o.appendFormat("\tjmp\t%s_ai\n%s_aid:\n\tadd\tqword ptr [rsp+112], 1024\n\tjmp\t%s_ak\n%s_akd:\n\tadd\tqword ptr [rsp+104], 32\n\tjmp\t%s_aj\n%s_ajd:\n\ttilerelease\n\tmov\tqword ptr [rsp+40], 0\n\tmov\trax, [rsp+88]\n\tmov\t[rsp+48], rax\n", l, l, l, l, l, l);
        o.appendFormat("\tmov\trax, [rsp+96]\n\tmov\t[rsp+56], rax\n\tlea\trax, [rip + %s_ae1]\n\tmov\t[rsp+64], rax\n\tjmp\t%s_vg\n%s_ae1:\n\tmov\trax, [rsp+88]\n\tmov\t[rsp+40], rax\n\tmov\trax, [rsp+80]\n\tmov\t[rsp+48], rax\n\tmov\tqword ptr [rsp+56], 0\n\tlea\trax, [rip + %s_ae2]\n", l, l, l, l);
        o.appendFormat("\tmov\t[rsp+64], rax\n\tjmp\t%s_vg\n%s_ae2:\n\tadd\trsp, 69760\n\tjmp\t%s_fin\n", l, l, l);
        o.appendFormat("\t.data\n%s_vs:\n\t.byte\t0\n\t.p2align 6\n%s_tc:\n\t.byte\t1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0\n\t.byte\t64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0, 64, 0\n\t.byte\t0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0\n\t.byte\t16, 16, 16, 16, 16, 16, 16, 16, 0, 0, 0, 0, 0, 0, 0, 0\n%s_ek:\n\t.asciz\t\"XC_MATMUL_KERNEL\"\n%s_nk:\n\t.asciz\t\"XC_MATMUL_NOTE\"\n%s_n1:\n\t.ascii\t\"xc: int8 matmul: vnni\"\n\t.byte\t10\n%s_n2:\n\t.ascii\t\"xc: int8 matmul: widened\"\n\t.byte\t10\n%s_n3:\n\t.ascii\t\"xc: int8 matmul: amx\"\n\t.byte\t10\n\t.text\n", l, l, l, l, l, l, l);
        return o;
        }

    String* x86GemmKernel(bool f64, String* tier, String* sym, bool fusedAsked)
        {
        bool v512 = tier.equals(String.withCString("avx512"));
        bool v256 = tier.equals(String.withCString("avx2"));
        bool vex = v512 || v256;
        bool fused = fusedAsked && vex;
        u8* R = v512 ? "zmm" : (v256 ? "ymm" : "xmm");
        u8* W = v512 ? "zmmword" : (v256 ? "ymmword" : "xmmword");
        i32 vb = v512 ? (i32)64 : (v256 ? (i32)32 : (i32)16);
        i32 es = f64 ? (i32)8 : (i32)4;
        i32 vl = vb / es;
        u8* P = f64 ? "pd" : "ps";
        u8* S = f64 ? "sd" : "ss";
        String* L = String.withCString(".Lxg_");
        for (u32 i = (u32)0; i < sym.byteLength(); i = i + (u32)1)
            L.appendByte(sym.byteAt(i) == (u8)'$' ? (u8)'_' : sym.byteAt(i));
        u8* l = L.cString();
        String* o = new String();
        o.appendFormat("\t.text\n\t.p2align 4\n%s:\n", sym.cString());
        o.appendCString("\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n");
        o.appendCString("\tmov\tr12, rdi\n\tmov\tr13, rsi\n\tmov\tr14, rdx\n\tmov\tr15d, ecx\n\tmov\trbx, rcx\n\tshr\trbx, 32\n"
                        "\tmov\tebp, r8d\n\tmov\tr10d, r9d\n\tmov\tr11d, [rsp+56]\n\tmov\tedi, [rsp+64]\n");
        o.appendFormat("\ttest\tr15, r15\n\tjz\t%s_one\n\ttest\trbx, rbx\n\tjz\t%s_one\n", l, l);
        o.appendFormat("\tcmp\trdi, rbx\n\tjb\t%s_zero\n", l);
        o.appendCString("\tlea\trcx, [r15-1]\n\timul\trcx, rdi\n\tadd\trcx, rbx\n\tlea\trdx, [rcx-1]\n\tshr\trdx, 32\n");
        o.appendFormat("\tjnz\t%s_zero\n\tlea\trsi, [r14 + rcx*%d]\n\ttest\trbp, rbp\n\tjz\t%s_go\n", l, es, l);
        o.appendCString("\tlea\trdx, [r15-1]\n\timul\trdx, r10\n\tadd\trdx, rbp\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n");
        o.appendFormat("\tjnz\t%s_zero\n\tlea\trdx, [r12 + rdx*%d]\n\tcmp\tr14, rdx\n\tjae\t%s_na\n\tcmp\tr12, rsi\n\tjb\t%s_zero\n%s_na:\n",
                       l, es, l, l, l);
        o.appendCString("\tlea\trdx, [rbp-1]\n\timul\trdx, r11\n\tadd\trdx, rbx\n\tlea\trax, [rdx-1]\n\tshr\trax, 32\n");
        o.appendFormat("\tjnz\t%s_zero\n\tlea\trdx, [r13 + rdx*%d]\n\tcmp\tr14, rdx\n\tjae\t%s_nb\n\tcmp\tr13, rsi\n\tjb\t%s_zero\n%s_nb:\n",
                       l, es, l, l, l);
        o.appendCString("\tpxor\txmm7, xmm7\n");
        i32 svl = (i32)16 / es;
        for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1)
            {
            u8* rows = q == (u32)0 ? "r15" : "rbp";
            u8* cols = q == (u32)0 ? "rbp" : "rbx";
            u8* ld = q == (u32)0 ? "r10" : "r11";
            u8* base = q == (u32)0 ? "r12" : "r13";
            u8* tag = q == (u32)0 ? "sa" : "sb";
            o.appendFormat("\txor\tr8d, r8d\n%s_%sr:\n\tmov\trax, r8\n\timul\trax, %s\n\tlea\tr9, [%s + rax*%d]\n\txor\tecx, ecx\n",
                           l, tag, ld, base, es);
            o.appendFormat("%s_%sc:\n\tlea\trax, [rcx+%d]\n\tcmp\trax, %s\n\tja\t%s_%st\n", l, tag, svl, cols, l, tag);
            o.appendFormat("\tmovups\txmm0, [r9 + rcx*%d]\n\tcmp%s\txmm0, xmm0, 3\n\torps\txmm7, xmm0\n\tmov\trcx, rax\n\tjmp\t%s_%sc\n",
                           es, P, l, tag);
            o.appendFormat("%s_%st:\n\tcmp\trcx, %s\n\tjae\t%s_%sn\n\tmov%s\txmm0, [r9 + rcx*%d]\n\tcmp%s\txmm0, xmm0, 3\n\torps\txmm7, xmm0\n",
                           l, tag, cols, l, tag, S, es, P);
            o.appendFormat("\tinc\trcx\n\tjmp\t%s_%st\n%s_%sn:\n\tinc\tr8\n\tcmp\tr8, %s\n\tjb\t%s_%sr\n",
                           l, tag, l, tag, rows, l, tag);
            }
        o.appendFormat("\tpshufd\txmm0, xmm7, 78\n\tpor\txmm7, xmm0\n\tmovq\trax, xmm7\n\ttest\trax, rax\n\tjnz\t%s_zero\n", l);
        // two rows of C at a time; strides in bytes, row pointers that step
        i32 shf = f64 ? (i32)3 : (i32)2;
        // K in blocks of 256 (the reference explains); the frame holds A, C,
        // the block's first k, K and B, rbp the block's end, r13 B's row k0.
        o.appendFormat("%s_go:\n\tshl\tr10, %d\n\tshl\tr11, %d\n\tshl\trdi, %d\n",
                       l, shf, shf, shf);
        o.appendCString("\tsub\trsp, 48\n\tmov\t[rsp], r12\n\tmov\t[rsp+8], r14\n\tmov\tqword ptr [rsp+16], 0\n"
                        "\tmov\t[rsp+24], rbp\n\tmov\t[rsp+32], r13\n");
        o.appendFormat("%s_kb:\n\tmov\trax, [rsp+16]\n\tlea\trbp, [rax+%d]\n\tcmp\trbp, [rsp+24]\n\tjbe\t%s_kc\n\tmov\trbp, [rsp+24]\n"
                       "%s_kc:\n\tmov\tr13, rax\n\timul\tr13, r11\n\tadd\tr13, [rsp+32]\n"
                       "\tmov\tr9, [rsp]\n\tmov\trsi, [rsp+8]\n\txor\tr8d, r8d\n", l, (i32)256, l, l);
        o.appendFormat("%s_i:\n\tlea\trax, [r8+1]\n\tcmp\trax, r15\n\tjae\t%s_r1\n\tlea\tr12, [r9 + r10]\n\tlea\tr14, [rsi + rdi]\n", l, l);
        for (i32 nr = (i32)2; nr >= (i32)1; nr = nr - (i32)1)
            {
            String* G = nr == (i32)2 ? String.withFormat("%s_p", l) : String.withFormat("%s_s", l);
            u8* g = G.cString();
            if (nr == (i32)1)
                o.appendFormat("%s_r1:\n\tcmp\tr8, r15\n\tjae\t%s_end\n", l, l);
            o.appendCString("\txor\tecx, ecx\n");
            for (u32 w = (u32)0; w < (u32)2; w = w + (u32)1)
                {
                i32 nv = w == (u32)0 ? (i32)4 : (i32)1;
                String* T = String.withFormat("%s_j%d", g, nv);
                String* next = w == (u32)0 ? String.withFormat("%s_j1", g) : String.withFormat("%s_js", g);
                u8* t = T.cString();
                o.appendFormat("%s:\n\tlea\trax, [rcx+%d]\n\tcmp\trax, rbx\n\tja\t%s\n", t, nv * vl, next.cString());
                // the first k block from +0.0, a later one from C
                o.appendFormat("\tcmp\tqword ptr [rsp+16], 0\n\tjne\t%s_ld\n", t);
                for (i32 r = (i32)0; r < nr; r = r + (i32)1)
                    for (i32 u = (i32)0; u < nv; u = u + (i32)1)
                        {
                        i32 a = u + (i32)8 * r;
                        if (vex)
                            o.appendFormat("\tvxor%s\t%s%d, %s%d, %s%d\n", P, R, a, R, a, R, a);
                        else
                            o.appendFormat("\txor%s\t%s%d, %s%d\n", P, R, a, R, a);
                        }
                o.appendFormat("\tjmp\t%s_k0\n%s_ld:\n", t, t);
                for (i32 r = (i32)0; r < nr; r = r + (i32)1)
                    {
                    u8* rowCl = r == (i32)0 ? "rsi" : "r14";
                    for (i32 u = (i32)0; u < nv; u = u + (i32)1)
                        {
                        i32 a = u + (i32)8 * r;
                        if (vex)
                            o.appendFormat("\tvmovups\t%s%d, %s ptr [%s + rcx*%d + %d]\n", R, a, W, rowCl, es, u * vb);
                        else
                            o.appendFormat("\tmovups\txmm%d, [%s + rcx*%d + %d]\n", a, rowCl, es, u * vb);
                        }
                    }
                o.appendFormat("%s_k0:\n\tlea\trdx, [r13 + rcx*%d]\n\tmov\trax, [rsp+16]\n\tcmp\trax, rbp\n\tjae\t%s_st\n%s_k:\n", t, es, t, t);
                for (i32 r = (i32)0; r < nr; r = r + (i32)1)
                    {
                    u8* rowA = r == (i32)0 ? "r9" : "r12";
                    i32 bc = r == (i32)0 ? (i32)4 : (i32)12;
                    if (vex)
                        o.appendFormat("\tvbroadcast%s\t%s%d, [%s + rax*%d]\n", f64 ? "sd" : "ss", R, bc, rowA, es);
                    else
                        o.appendFormat("\tmov%s\txmm%d, [%s + rax*%d]\n\tshuf%s\txmm%d, xmm%d, 0\n", S, bc, rowA, es, P, bc, bc);
                    }
                for (i32 u = (i32)0; u < nv; u = u + (i32)1)
                    {
                    if (vex)
                        o.appendFormat("\tvmovups\t%s5, %s ptr [rdx+%d]\n", R, W, u * vb);
                    else
                        o.appendFormat("\tmovups\txmm5, [rdx+%d]\n", u * vb);
                    for (i32 r = (i32)0; r < nr; r = r + (i32)1)
                        {
                        i32 bc = r == (i32)0 ? (i32)4 : (i32)12;
                        i32 tmp = r == (i32)0 ? (i32)6 : (i32)13;
                        i32 acc = u + (i32)8 * r;
                        if (fused)
                            o.appendFormat("\tvfmadd231%s\t%s%d, %s%d, %s5\n", P, R, acc, R, bc, R);
                        else if (vex)
                            o.appendFormat("\tvmul%s\t%s%d, %s%d, %s5\n\tvadd%s\t%s%d, %s%d, %s%d\n",
                                           P, R, tmp, R, bc, R, P, R, acc, R, acc, R, tmp);
                        else
                            o.appendFormat("\tmovaps\txmm%d, xmm%d\n\tmul%s\txmm%d, xmm5\n\tadd%s\txmm%d, xmm%d\n",
                                           tmp, bc, P, tmp, P, acc, tmp);
                        }
                    }
                o.appendFormat("\tadd\trdx, r11\n\tinc\trax\n\tcmp\trax, rbp\n\tjb\t%s_k\n%s_st:\n", t, t);
                for (i32 r = (i32)0; r < nr; r = r + (i32)1)
                    {
                    u8* rowC = r == (i32)0 ? "rsi" : "r14";
                    for (i32 u = (i32)0; u < nv; u = u + (i32)1)
                        {
                        i32 acc = u + (i32)8 * r;
                        if (vex)
                            o.appendFormat("\tvmovups\t%s ptr [%s + rcx*%d + %d], %s%d\n", W, rowC, es, u * vb, R, acc);
                        else
                            o.appendFormat("\tmovups\t[%s + rcx*%d + %d], xmm%d\n", rowC, es, u * vb, acc);
                        }
                    }
                o.appendFormat("\tadd\trcx, %d\n\tjmp\t%s\n", nv * vl, t);
                }
            o.appendFormat("%s_js:\n\tcmp\trcx, rbx\n\tjae\t%s_in\n", g, g);
            for (i32 r = (i32)0; r < nr; r = r + (i32)1)
                {
                u8* rowA = r == (i32)0 ? "r9" : "r12";
                u8* rowC = r == (i32)0 ? "rsi" : "r14";
                o.appendFormat("\txorps\txmm0, xmm0\n\tmov\trax, [rsp+16]\n\ttest\trax, rax\n\tjz\t%s_sz%d\n\tmov%s\txmm0, [%s + rcx*%d]\n",
                               g, r, S, rowC, es);
                o.appendFormat("%s_sz%d:\n\tlea\trdx, [r13 + rcx*%d]\n\tcmp\trax, rbp\n\tjae\t%s_ss%d\n", g, r, es, g, r);
                if (fused)
                    o.appendFormat("%s_sk%d:\n\tmov%s\txmm1, [%s + rax*%d]\n\tvfmadd231%s\txmm0, xmm1, [rdx]\n\tadd\trdx, r11\n\tinc\trax\n\tcmp\trax, rbp\n\tjb\t%s_sk%d\n",
                                   g, r, S, rowA, es, S, g, r);
                else
                    o.appendFormat("%s_sk%d:\n\tmov%s\txmm1, [%s + rax*%d]\n\tmul%s\txmm1, [rdx]\n\tadd%s\txmm0, xmm1\n\tadd\trdx, r11\n\tinc\trax\n\tcmp\trax, rbp\n\tjb\t%s_sk%d\n",
                                   g, r, S, rowA, es, S, S, g, r);
                o.appendFormat("%s_ss%d:\n\tmov%s\t[%s + rcx*%d], xmm0\n", g, r, S, rowC, es);
                }
            o.appendFormat("\tinc\trcx\n\tjmp\t%s_js\n%s_in:\n", g, g);
            if (nr == (i32)2)
                o.appendFormat("\tlea\tr9, [r9 + r10*2]\n\tlea\trsi, [rsi + rdi*2]\n\tadd\tr8, 2\n\tjmp\t%s_i\n", l);
            }
        // the next k block
        o.appendFormat("%s_end:\n\tmov\t[rsp+16], rbp\n\tcmp\trbp, [rsp+24]\n\tjb\t%s_kb\n\tadd\trsp, 48\n", l, l);
        if (vex)
            o.appendCString("\tvzeroupper\n");
        o.appendFormat("%s_one:\n\tmov\teax, 1\n\tjmp\t%s_ret\n%s_zero:\n\txor\teax, eax\n%s_ret:\n", l, l, l, l);
        o.appendCString("\tpop\tr15\n\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n\tret\n");
        return o;
        }

    // The skinny product's kernels (#927): ParSkinny's outputs for m <= 8
    // rows of x and a row-contiguous weight of f32, bf16 or f16 (`t` 0, 1,
    // 2), widened in the registers; `tier` 1 base, 2 avx2, 3 avx512. rdi
    // points to eight words: x, w at the first output's row, c at the first
    // output of row 0, m, the outputs n, k, the weight's row stride in bytes
    // and c's row stride in bytes (c's outputs contiguous). x is k-major
    // (k x 8, the padding anything) for m > 1, else x's one row. Each output
    // is the k-ordered chain from +0.0, a multiply and an add each rounded, x
    // the multiply's first operand and the sum the add's: the scalar loop's
    // results, bit for bit. The lanes are outputs: a block of the weight's
    // rows (8 at avx2, 16 at avx512) by as many k is loaded, widened and
    // transposed in the registers, and each k's column of it multiplies x's
    // element broadcast. avx2 with m > 4, short of registers for that, takes
    // x's rows as the lanes instead (one vector of sums per output, 8
    // outputs a pass, the weight's element broadcast). The result is the
    // outputs done (a multiple of the pass); the rest are the caller's. The
    // base tier does none. System V only: ParGemm calls it on Linux and
    // macOS.
    static String* xsRow(u32 r, i32 off)
        {
        u32 g = r / (u32)4;
        u8* p = g == (u32)0 ? "rbx" : (g == (u32)1 ? "rbp" : (g == (u32)2 ? "r13" : "r14"));
        u32 q = r % (u32)4;
        u8* ix = q == (u32)0 ? "" : (q == (u32)1 ? " + rcx" : (q == (u32)2 ? " + rcx*2" : " + rdx"));
        if (off == (i32)0)
            return String.withFormat("[%s%s]", p, ix);
        return String.withFormat("[%s%s + %d]", p, ix, off);
        }

    // The weight's elements widened into register d: bf16 by a shift, f16
    // converted (exact); `src` a memory operand of half d's width.
    static void xsWiden(String* o, u32 t, u8* R, i32 d, u8* HW, String* src)
        {
        if (t == (u32)1)
            o.appendFormat("\tvpmovzxwd\t%s%d, %s ptr %s\n\tvpslld\t%s%d, %s%d, 16\n", R, d, HW, src.cString(), R, d, R, d);
        else
            o.appendFormat("\tvcvtph2ps\t%s%d, %s ptr %s\n", R, d, HW, src.cString());
        }

    // One binary step of a transpose on renamed registers: s = hi-op(a, b),
    // a = lo-op(a, b) (an immediate each unless negative); b is then free.
    static void xsPair(String* o, u8* mh, u8* ml, u8* R, i32 s, i32 a, i32 b, i32 hi, i32 lo)
        {
        if (hi < (i32)0)
            o.appendFormat("\t%s\t%s%d, %s%d, %s%d\n\t%s\t%s%d, %s%d, %s%d\n", mh, R, s, R, a, R, b, ml, R, a, R, a, R, b);
        else
            o.appendFormat("\t%s\t%s%d, %s%d, %s%d, %d\n\t%s\t%s%d, %s%d, %s%d, %d\n", mh, R, s, R, a, R, b, hi, ml, R, a, R, a, R, b, lo);
        }

    // The transpose of vl rows of vl elements (8: ymm, 16: zmm), row r in
    // register r and vl free: on return tr[e] is the register of column e.
    static void xsTranspose(String* o, u8* R, u32 vl, i32* tr)
        {
        i32 sp = (i32)vl;
        i32* lo = new i32[8];
        i32* hi = new i32[8];
        i32* d = new i32[16];
        for (u32 p = (u32)0; p < vl / (u32)2; p = p + (u32)1)
            {
            i32 a = (i32)((u32)2 * p);
            xsPair(o, "vunpckhps", "vunpcklps", R, sp, a, a + (i32)1, (i32)-1, (i32)-1);
            lo[p] = a;
            hi[p] = sp;
            sp = a + (i32)1;
            }
        // d[4q + c]: column c of each 128-bit lane, rows 4q to 4q + 3
        for (u32 q = (u32)0; q < vl / (u32)4; q = q + (u32)1)
            for (u32 h = (u32)0; h < (u32)2; h = h + (u32)1)
                {
                i32 a = h == (u32)0 ? lo[(u32)2 * q] : hi[(u32)2 * q];
                i32 b = h == (u32)0 ? lo[(u32)2 * q + (u32)1] : hi[(u32)2 * q + (u32)1];
                xsPair(o, "vshufps", "vshufps", R, sp, a, b, (i32)238, (i32)68);
                d[(u32)4 * q + (u32)2 * h] = a;
                d[(u32)4 * q + (u32)2 * h + (u32)1] = sp;
                sp = b;
                }
        if (vl == (u32)8)
            {
            for (u32 c = (u32)0; c < (u32)4; c = c + (u32)1)
                {
                i32 a = d[c];
                xsPair(o, "vperm2f128", "vperm2f128", R, sp, a, d[(u32)4 + c], (i32)49, (i32)32);
                tr[c] = a;
                tr[c + (u32)4] = sp;
                sp = d[(u32)4 + c];
                }
            }
        else
            {
            // e[8r + c] columns c and c + 8, f[8r + c] c + 4 and c + 12, of
            // rows 8r to 8r + 7
            i32* e = new i32[16];
            for (u32 r = (u32)0; r < (u32)2; r = r + (u32)1)
                for (u32 c = (u32)0; c < (u32)4; c = c + (u32)1)
                    {
                    i32 a = d[(u32)8 * r + c];
                    i32 b = d[(u32)8 * r + (u32)4 + c];
                    xsPair(o, "vshuff32x4", "vshuff32x4", R, sp, a, b, (i32)221, (i32)136);
                    e[(u32)8 * r + c] = a;
                    e[(u32)8 * r + (u32)4 + c] = sp;
                    sp = b;
                    }
            for (u32 c = (u32)0; c < (u32)8; c = c + (u32)1)
                {
                i32 a = e[c];
                i32 b = e[(u32)8 + c];
                xsPair(o, "vshuff32x4", "vshuff32x4", R, sp, a, b, (i32)221, (i32)136);
                tr[c] = a;
                tr[c + (u32)8] = sp;
                sp = b;
                }
            delete e;
            }
        delete lo;
        delete hi;
        delete d;
        }

    String* x86SkinnyKernel(u32 t, u32 tier, String* sym)
        {
        String* o = new String();
        o.appendFormat("\t.text\n\t.p2align 4\n%s:\n", sym.cString());
        if (tier == (u32)1)
            {
            o.appendCString("\txor\teax, eax\n\tret\n");
            return o;
            }
        String* L = String.withCString(".Lxs_");
        for (u32 i = (u32)0; i < sym.byteLength(); i = i + (u32)1)
            L.appendByte(sym.byteAt(i) == (u8)'$' ? (u8)'_' : sym.byteAt(i));
        u8* l = L.cString();
        bool v512 = tier == (u32)3;
        u8* R = v512 ? "zmm" : "ymm";
        u8* W = v512 ? "zmmword" : "ymmword";
        u8* HW = v512 ? "ymmword" : "xmmword";
        i32 vl = v512 ? (i32)16 : (i32)8;
        i32 es = t == (u32)0 || t == (u32)3 ? (i32)4 : (i32)2;
        o.appendCString("\tpush\trbx\n\tpush\trbp\n\tpush\tr12\n\tpush\tr13\n\tpush\tr14\n\tpush\tr15\n\tsub\trsp, 360\n"
                        "\tmov\tr8, [rdi]\n\tmov\tr9, [rdi+8]\n\tmov\tr10, [rdi+16]\n\tmov\tr11, [rdi+24]\n\tmov\trsi, [rdi+32]\n"
                        "\tmov\trax, [rdi+40]\n\tmov\t[rsp+352], rax\n\tmov\trcx, [rdi+48]\n\tmov\tr12, [rdi+56]\n"
                        "\tlea\trdx, [rcx + rcx*2]\n\txor\teax, eax\n");
        for (i32 m = (i32)1; m <= (i32)8; m = m + (i32)1)
            o.appendFormat("\tcmp\tr11, %d\n\tje\t%s_m%d\n", m, l, m);
        o.appendFormat("\tjmp\t%s_ret\n", l);
        for (i32 m = (i32)1; m <= (i32)8; m = m + (i32)1)
            {
            String* B = String.withFormat("%s_m%d", l, m);
            u8* b = B.cString();
            o.appendFormat("%s:\n", b);
            if (t == (u32)3)
                xsColsPass(o, (u32)m, b, R, W, v512);
            else if (v512 || m <= (i32)4)
                xsRowsPass(o, t, (u32)m, b, R, W, HW, vl, es);
            else
                xsLanesPass(o, t, (u32)m, b, es);
            o.appendFormat("\tjmp\t%s_ret\n", l);
            }
        o.appendFormat("%s_ret:\n\tadd\trsp, 360\n\tvzeroupper\n", l);
        o.appendCString("\tpop\tr15\n\tpop\tr14\n\tpop\tr13\n\tpop\tr12\n\tpop\trbp\n\tpop\trbx\n\tret\n");
        return o;
        }

    // The weight's row pointers for the pass at output rax.
    static void xsRowPtrs(String* o, i32 groups)
        {
        o.appendCString("\tmov\trbx, rax\n\timul\trbx, rcx\n\tadd\trbx, r9\n");
        if (groups > (i32)1)
            o.appendCString("\tlea\trbp, [rbx + rcx*4]\n");
        if (groups > (i32)2)
            o.appendCString("\tlea\tr13, [rbp + rcx*4]\n\tlea\tr14, [r13 + rcx*4]\n");
        }

    static void xsStep(String* o, i32 groups, i32 by)
        {
        for (i32 g = (i32)0; g < groups; g = g + (i32)1)
            o.appendFormat("\tadd\t%s, %d\n", g == (i32)0 ? "rbx" : (g == (i32)1 ? "rbp" : (g == (i32)2 ? "r13" : "r14")), by);
        }

    // Rows of x broadcast, the lanes vl outputs: rows in registers 0 to
    // vl - 1 (vl the free one), sums in 24 + i (zmm) or 12 + i (ymm), the
    // broadcast in vl + 1, the product in vl + 2.
    static void xsRowsPass(String* o, u32 t, u32 m, u8* b, u8* R, u8* W, u8* HW, i32 vl, i32 es)
        {
        i32 groups = vl / (i32)4;
        i32 xmp = m == (u32)1 ? (i32)1 : (i32)8;
        i32 a0 = vl == (i32)16 ? (i32)24 : (i32)12;
        i32 bc = vl + (i32)1;
        i32 pr = vl + (i32)2;
        o.appendFormat("%sb:\n\tmov\tr11, rsi\n\tsub\tr11, rax\n\tcmp\tr11, %d\n\tjb\t%sd\n", b, vl, b);
        xsRowPtrs(o, groups);
        o.appendCString("\tmov\trdi, r8\n");
        for (u32 i = (u32)0; i < m; i = i + (u32)1)
            o.appendFormat("\tvxorps\t%s%d, %s%d, %s%d\n", R, a0 + (i32)i, R, a0 + (i32)i, R, a0 + (i32)i);
        o.appendFormat("\tmov\tr11, [rsp+352]\n%sk:\n\tcmp\tr11, %d\n\tjb\t%st\n", b, vl, b);
        for (i32 r = (i32)0; r < vl; r = r + (i32)1)
            {
            if (t == (u32)0)
                o.appendFormat("\tvmovups\t%s%d, %s ptr %s\n", R, r, W, xsRow((u32)r, (i32)0).cString());
            else
                xsWiden(o, t, R, r, HW, xsRow((u32)r, (i32)0));
            }
        i32* tr = new i32[16];
        xsTranspose(o, R, (u32)vl, tr);
        for (i32 e = (i32)0; e < vl; e = e + (i32)1)
            for (u32 i = (u32)0; i < m; i = i + (u32)1)
                {
                i32 a = a0 + (i32)i;
                o.appendFormat("\tvbroadcastss\t%s%d, dword ptr [rdi + %d]\n\tvmulps\t%s%d, %s%d, %s%d\n\tvaddps\t%s%d, %s%d, %s%d\n",
                               R, bc, (e * xmp + (i32)i) * (i32)4, R, pr, R, bc, R, tr[e], R, a, R, a, R, pr);
                }
        delete tr;
        xsStep(o, groups, vl * es);
        o.appendFormat("\tadd\trdi, %d\n\tsub\tr11, %d\n\tjmp\t%sk\n", vl * xmp * (i32)4, vl, b);
        // a k past the last whole block: its column gathered through the frame
        o.appendFormat("%st:\n\ttest\tr11, r11\n\tjz\t%ss\n", b, b);
        for (i32 r = (i32)0; r < vl; r = r + (i32)1)
            {
            String* src = xsRow((u32)r, (i32)0);
            if (t == (u32)0)
                o.appendFormat("\tmov\tr15d, dword ptr %s\n\tmov\tdword ptr [rsp + %d], r15d\n", src.cString(), (i32)256 + (i32)4 * r);
            else if (t == (u32)1)
                o.appendFormat("\tmovzx\tr15d, word ptr %s\n\tshl\tr15d, 16\n\tmov\tdword ptr [rsp + %d], r15d\n", src.cString(), (i32)256 + (i32)4 * r);
            else
                o.appendFormat("\tmovzx\tr15d, word ptr %s\n\tmov\tword ptr [rsp + %d], r15w\n", src.cString(), (i32)320 + (i32)2 * r);
            }
        if (t == (u32)2)
            o.appendFormat("\tvcvtph2ps\t%s0, %s ptr [rsp + 320]\n", R, HW);
        else
            o.appendFormat("\tvmovups\t%s0, %s ptr [rsp + 256]\n", R, W);
        for (u32 i = (u32)0; i < m; i = i + (u32)1)
            {
            i32 a = a0 + (i32)i;
            o.appendFormat("\tvbroadcastss\t%s%d, dword ptr [rdi + %d]\n\tvmulps\t%s%d, %s%d, %s0\n\tvaddps\t%s%d, %s%d, %s%d\n",
                           R, bc, (i32)i * (i32)4, R, pr, R, bc, R, R, a, R, a, R, pr);
            }
        xsStep(o, groups, es);
        o.appendFormat("\tadd\trdi, %d\n\tdec\tr11\n\tjmp\t%st\n", xmp * (i32)4, b);
        o.appendFormat("%ss:\n\tlea\tr15, [r10 + rax*4]\n", b);
        for (u32 i = (u32)0; i < m; i = i + (u32)1)
            {
            o.appendFormat("\tvmovups\t%s ptr [r15], %s%d\n", W, R, a0 + (i32)i);
            if (i + (u32)1 < m)
                o.appendCString("\tadd\tr15, r12\n");
            }
        o.appendFormat("\tadd\trax, %d\n\tjmp\t%sb\n%sd:\n", vl, b, b);
        }

    // A column-contiguous f32 weight (`t` 3, __xt_x86_skinnyc_f32): w[k][j]
    // at w + k * (the args' seventh word, the row stride in bytes) + j, x as
    // for the rows. The lanes are outputs: for each k in order a run of
    // outputs (4 vectors, 2 or 1 by m) is multiplied by x's element
    // broadcast, x the multiply's first operand and the sum the add's. k
    // goes in blocks of 4 rows, each block over every run, the sums kept in
    // c between blocks: each of the block's rows is then read straight along
    // (rows a multiple of 4 KB apart share an L1 set: 4 a thread keep the
    // core's two threads within its ways).
    static void xsColsPass(String* o, u32 m, u8* b, u8* R, u8* W, bool v512)
        {
        u32 vv = v512 ? (m <= (u32)7 ? (u32)4 : (u32)2) : (m <= (u32)3 ? (u32)4 : (m <= (u32)6 ? (u32)2 : (u32)1));
        i32 vb = v512 ? (i32)64 : (i32)32;
        i32 run = (i32)vv * vb / (i32)4;
        i32 bc = v512 ? (i32)30 : (i32)14;
        i32 pr = bc + (i32)1;
        // k in blocks of 4 rows (r13 the block's first k, r14 its rows), every
        // run of the outputs a block, the sums kept in c between blocks
        o.appendFormat("\txor\tr13d, r13d\n%skb:\n\tmov\tr14, [rsp+352]\n\tsub\tr14, r13\n\tcmp\tr14, 4\n\tjbe\t%skc\n\tmov\tr14, 4\n%skc:\n\txor\teax, eax\n", b, b, b);
        o.appendFormat("%sb:\n\tmov\tr11, rsi\n\tsub\tr11, rax\n\tcmp\tr11, %d\n\tjb\t%sbe\n\tmov\trbx, r13\n\timul\trbx, rcx\n\tadd\trbx, r9\n\tlea\trbx, [rbx + rax*4]\n", b, run, b);
        if (m == (u32)1)
            o.appendCString("\tlea\trdi, [r8 + r13*4]\n");
        else
            o.appendCString("\tmov\trdi, r13\n\tshl\trdi, 5\n\tadd\trdi, r8\n");
        o.appendFormat("\tlea\tr15, [r10 + rax*4]\n\ttest\tr13, r13\n\tjnz\t%sl\n", b);
        for (u32 a = (u32)0; a < m * vv; a = a + (u32)1)
            o.appendFormat("\tvxorps\t%s%d, %s%d, %s%d\n", R, (i32)a, R, (i32)a, R, (i32)a);
        o.appendFormat("\tjmp\t%sz\n%sl:\n", b, b);
        for (u32 i = (u32)0; i < m; i = i + (u32)1)
            {
            for (u32 v = (u32)0; v < vv; v = v + (u32)1)
                o.appendFormat("\tvmovups\t%s%d, %s ptr [r15 + %d]\n", R, (i32)(i * vv + v), W, (i32)v * vb);
            if (i + (u32)1 < m)
                o.appendCString("\tadd\tr15, r12\n");
            }
        o.appendFormat("%sz:\n\tmov\tr11, r14\n%sk:\n\ttest\tr11, r11\n\tjz\t%ss\n", b, b, b);
        for (u32 i = (u32)0; i < m; i = i + (u32)1)
            {
            o.appendFormat("\tvbroadcastss\t%s%d, dword ptr [rdi + %d]\n", R, bc, (i32)i * (i32)4);
            for (u32 v = (u32)0; v < vv; v = v + (u32)1)
                {
                i32 a = (i32)(i * vv + v);
                o.appendFormat("\tvmulps\t%s%d, %s%d, %s ptr [rbx + %d]\n\tvaddps\t%s%d, %s%d, %s%d\n", R, pr, R, bc, W, (i32)v * vb, R, a, R, a, R, pr);
                }
            }
        o.appendFormat("\tadd\trbx, rcx\n\tadd\trdi, %d\n\tdec\tr11\n\tjmp\t%sk\n%ss:\n\tlea\tr15, [r10 + rax*4]\n", m == (u32)1 ? (i32)4 : (i32)32, b, b);
        for (u32 i = (u32)0; i < m; i = i + (u32)1)
            {
            for (u32 v = (u32)0; v < vv; v = v + (u32)1)
                o.appendFormat("\tvmovups\t%s ptr [r15 + %d], %s%d\n", W, (i32)v * vb, R, (i32)(i * vv + v));
            if (i + (u32)1 < m)
                o.appendCString("\tadd\tr15, r12\n");
            }
        o.appendFormat("\tadd\trax, %d\n\tjmp\t%sb\n%sbe:\n\tadd\tr13, r14\n\tcmp\tr13, [rsp+352]\n\tjb\t%skb\n", run, b, b, b);
        }

    // avx2, m 5 to 8: x's rows are the lanes (x k-major, 8 a k), one ymm of
    // sums per output (ymm0-7), 8 outputs a pass; x's vector in ymm8, the
    // weight's element broadcast in ymm9, the product in ymm10. bf16 and f16
    // blocks are widened into the frame first. The sums go out through the
    // frame, a row at a time.
    static void xsLanesPass(String* o, u32 t, u32 m, u8* b, i32 es)
        {
        o.appendFormat("%sb:\n\tmov\tr11, rsi\n\tsub\tr11, rax\n\tcmp\tr11, 8\n\tjb\t%sd\n", b, b);
        xsRowPtrs(o, (i32)2);
        o.appendCString("\tmov\trdi, r8\n");
        for (i32 j = (i32)0; j < (i32)8; j = j + (i32)1)
            o.appendFormat("\tvxorps\tymm%d, ymm%d, ymm%d\n", j, j, j);
        o.appendFormat("\tmov\tr11, [rsp+352]\n%sk:\n\tcmp\tr11, 8\n\tjb\t%st\n", b, b);
        if (t != (u32)0)
            for (i32 j = (i32)0; j < (i32)8; j = j + (i32)1)
                {
                xsWiden(o, t, "ymm", (i32)11, "xmmword", xsRow((u32)j, (i32)0));
                o.appendFormat("\tvmovups\tymmword ptr [rsp + %d], ymm11\n", (i32)32 * j);
                }
        for (i32 e = (i32)0; e < (i32)8; e = e + (i32)1)
            {
            o.appendFormat("\tvmovups\tymm8, ymmword ptr [rdi + %d]\n", (i32)32 * e);
            for (i32 j = (i32)0; j < (i32)8; j = j + (i32)1)
                {
                if (t == (u32)0)
                    o.appendFormat("\tvbroadcastss\tymm9, dword ptr %s\n", xsRow((u32)j, (i32)4 * e).cString());
                else
                    o.appendFormat("\tvbroadcastss\tymm9, dword ptr [rsp + %d]\n", (i32)32 * j + (i32)4 * e);
                o.appendFormat("\tvmulps\tymm10, ymm8, ymm9\n\tvaddps\tymm%d, ymm%d, ymm10\n", j, j);
                }
            }
        xsStep(o, (i32)2, (i32)8 * es);
        o.appendFormat("\tadd\trdi, 256\n\tsub\tr11, 8\n\tjmp\t%sk\n", b);
        o.appendFormat("%st:\n\ttest\tr11, r11\n\tjz\t%ss\n\tvmovups\tymm8, ymmword ptr [rdi]\n", b, b);
        for (i32 j = (i32)0; j < (i32)8; j = j + (i32)1)
            {
            String* src = xsRow((u32)j, (i32)0);
            if (t == (u32)0)
                o.appendFormat("\tvbroadcastss\tymm9, dword ptr %s\n", src.cString());
            else if (t == (u32)1)
                o.appendFormat("\tmovzx\tr15d, word ptr %s\n\tshl\tr15d, 16\n\tvmovd\txmm9, r15d\n\tvbroadcastss\tymm9, xmm9\n", src.cString());
            else
                o.appendFormat("\tmovzx\tr15d, word ptr %s\n\tvmovd\txmm9, r15d\n\tvcvtph2ps\txmm9, xmm9\n\tvbroadcastss\tymm9, xmm9\n", src.cString());
            o.appendFormat("\tvmulps\tymm10, ymm8, ymm9\n\tvaddps\tymm%d, ymm%d, ymm10\n", j, j);
            }
        xsStep(o, (i32)2, es);
        o.appendFormat("\tadd\trdi, 32\n\tdec\tr11\n\tjmp\t%st\n%ss:\n", b, b);
        for (i32 j = (i32)0; j < (i32)8; j = j + (i32)1)
            o.appendFormat("\tvmovups\tymmword ptr [rsp + %d], ymm%d\n", (i32)32 * j, j);
        o.appendCString("\tlea\tr15, [r10 + rax*4]\n");
        for (u32 i = (u32)0; i < m; i = i + (u32)1)
            {
            for (i32 j = (i32)0; j < (i32)8; j = j + (i32)1)
                o.appendFormat("\tmov\tr11d, dword ptr [rsp + %d]\n\tmov\tdword ptr [r15 + %d], r11d\n", (i32)32 * j + (i32)4 * (i32)i, (i32)4 * j);
            if (i + (u32)1 < m)
                o.appendCString("\tadd\tr15, r12\n");
            }
        o.appendFormat("\tadd\trax, 8\n\tjmp\t%sb\n%sd:\n", b, b);
        }

    static bool simdHas(IRModule* m, String* name)
        {
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            if (((IRFunc*)m.funcs().get(f)).name().equals(name))
                return true;
        return false;
        }

    void emitRetain(IRInsn* n)
        {
        if (n.ops().count() < (u32)1)
            return;
        u32 lbl = _arcLabel;
        _arcLabel = _arcLabel + (u32)1;
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
        arcSmallTest(lbl, false);
        // The increment first, and the flags after it: a result of 1 or less
        // (signed) is a count that was 0 (the object is DESTROYING: its
        // release took it to 0 and dealloc is running, and retaining it would
        // run dealloc again, bug 038), one in the dying range, or a forward to
        // an owner (#636). arcForward's stub sorts them out of line, so a live
        // count costs the add and one branch. `lock` is what makes the
        // read-modify-write indivisible; a plain add loses one thread's
        // increment.
        if (_atomicArc)
            _out.appendCString("\tlock add\tdword ptr [rax-4], 1\n");
        else
            _out.appendCString("\tadd\tdword ptr [rax-4], 1\n");
        _out.appendFormat("\tjle\t.L_arcf_%lu\n", lbl);
        arcForward(lbl, false);
        _out.appendFormat(".L_arc_%lu:\n", lbl);
        }

    // The out-of-line half of a retain or release (#636), after the function's
    // last block, where the inline half's flags sent it. rax is the object and
    // its count has had the operation applied. A count from 0xC0000000 up
    // forwards to an owner (an instance held inside another, or an array
    // element), the distance back at -8: the operation is undone, rax walks to
    // the outermost owner, and the retain or release is done there. A dying
    // count (0, or the dying range) is left as the inline code always left it.
    // It joins at .L_arc_N; no label goes into the hot path, so the copy
    // propagation reads it as before. rax and rcx only. As the reference.
    // The test before a retain's or release's count (#636 3b). A pointer
    // below 0x10000 is a sentinel and is skipped. With the class-array arena
    // (glibc), the one compare is against the arena's end instead, so an
    // ordinary object pays nothing: out of line, a sentinel is still skipped,
    // and an arena pointer (an element of an array of instances, or the array)
    // goes to the runtime, which counts its array.
    void arcSmallTest(u32 lbl, bool isRelease)
        {
        if (!_classArena)
            {
            _out.appendFormat("\tcmp\trax, 0x10000\n\tjb\t.L_arc_%lu\n", lbl);
            return;
            }
        _out.appendFormat("\tcmp\trax, 0x70000000\n\tjb\t.L_arcs_%lu\n", lbl);
        String* stub = String.withFormat(".L_arcs_%lu:\n\tcmp\trax, 0x10000\n\tjb\t.L_arc_%lu\n", lbl, lbl);
        if (isRelease)
            {
            // A release is a call already (it may dealloc).
            stub.appendFormat("\tmov\t%s, rax\n", arg0Reg(_win64).cString());
            String* hot = _out;
            _out = stub;
            emitRTCall(String.withCString("_xtc_release_tagged"));
            _out = hot;
            }
        else
            // A retain is not a call: the trampoline keeps every register.
            stub.appendCString("\tcall\t_xtc_retain_tagged_regs\n");
        stub.appendFormat("\tjmp\t.L_arc_%lu\n", lbl);
        if (_edgeStubs != (String*)0)
            _edgeStubs.append(stub);
        }

    void arcForward(u32 lbl, bool isRelease)
        {
        String* lk = _atomicArc ? String.withCString("lock ") : String.withCString("");
        String* stub = String.withFormat(".L_arcf_%lu:\n", lbl);
        if (!isRelease)
            {
            stub.appendFormat("\tcmp\tdword ptr [rax-4], 1\n\tje\t.L_arcu_%lu\n", lbl);
            stub.appendFormat("\tcmp\tdword ptr [rax-4], -1073741824\n\tjb\t.L_arc_%lu\n", lbl);
            stub.appendFormat("\t%ssub\tdword ptr [rax-4], 1\n", lk.cString());
            }
        else
            {
            stub.appendFormat("\tcmp\tdword ptr [rax-4], -1\n\tje\t.L_arcu_%lu\n", lbl);
            stub.appendFormat("\tcmp\tdword ptr [rax-4], -1073741825\n\tjb\t.L_arc_%lu\n", lbl);
            stub.appendFormat("\t%sadd\tdword ptr [rax-4], 1\n", lk.cString());
            }
        stub.appendFormat(".L_arcw_%lu:\n\tmov\tecx, dword ptr [rax-8]\n\tsub\trax, rcx\n", lbl);
        stub.appendFormat("\tcmp\tdword ptr [rax-4], -1073741824\n\tjae\t.L_arcw_%lu\n", lbl);
        if (!isRelease)
            {
            stub.appendFormat("\tcmp\tdword ptr [rax-4], 0\n\tje\t.L_arc_%lu\n", lbl);
            stub.appendFormat("\t%sadd\tdword ptr [rax-4], 1\n\tjmp\t.L_arc_%lu\n", lk.cString(), lbl);
            stub.appendFormat(".L_arcu_%lu:\n\t%ssub\tdword ptr [rax-4], 1\n", lbl, lk.cString());
            }
        else
            {
            if (_atomicArc)
                stub.appendFormat("\tmov\tecx, -1\n\tlock xadd\tdword ptr [rax-4], ecx\n\tcmp\tecx, 1\n\tjne\t.L_arc_%lu\n", lbl);
            else
                stub.appendFormat("\tsub\tdword ptr [rax-4], 1\n\tjnz\t.L_arc_%lu\n", lbl);
            stub.appendFormat("\tmov\t%s, rax\n", arg0Reg(_win64).cString());
            String* hot = _out;
            _out = stub;
            emitRTCall(String.withCString("_xtc_dealloc"));
            _out = hot;
            stub.appendFormat("\tjmp\t.L_arc_%lu\n", lbl);
            stub.appendFormat(".L_arcu_%lu:\n\t%sadd\tdword ptr [rax-4], 1\n", lbl, lk.cString());
            }
        stub.appendFormat("\tjmp\t.L_arc_%lu\n", lbl);
        if (_edgeStubs != (String*)0)
            _edgeStubs.append(stub);
        else
            {
            _out.appendFormat("\tjmp\t.L_arcn_%lu\n", lbl);
            _out.append(stub);
            _out.appendFormat(".L_arcn_%lu:\n", lbl);
            }
        }

    void emitRelease(IRInsn* n)
        {
        if (n.ops().count() < (u32)1)
            return;
        u32 lbl = _arcLabel;
        _arcLabel = _arcLabel + (u32)1;
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
        arcSmallTest(lbl, true);
        if (_atomicArc)
            {
            // XADD returns the PREVIOUS value in the source register, so "I
            // took the last reference" is old == 1 — decided from this thread's
            // own exchange, never from a re-read two threads could both see as
            // zero. cx = -1 makes the exchange a decrement.
            _out.appendCString("\tmov\tecx, -1\n");
            _out.appendCString("\tlock xadd\tdword ptr [rax-4], ecx\n");
            _out.appendCString("\tcmp\tecx, 1\n");
            _out.appendFormat("\tjg\t.L_arc_%lu\n\tjne\t.L_arcf_%lu\n", lbl, lbl);
            }
        else
            {
            _out.appendCString("\tsub\tdword ptr [rax-4], 1\n");
            _out.appendFormat("\tjg\t.L_arc_%lu\n\tjne\t.L_arcf_%lu\n", lbl, lbl);
            }
        // Past 1 is still referenced; exactly 1 was the last reference; below
        // it (a dying count, or a forward to an owner, #636) goes out of line.
        arcForward(lbl, true);
        _out.appendFormat("\tmov\t%s, rax\n", arg0Reg(_win64).cString());
        emitRTCall(String.withCString("_xtc_dealloc"));
        _out.appendFormat(".L_arc_%lu:\n", lbl);
        }

    void emitWeakRegister(IRInsn* n)
        {
        if (n.ops().count() < (u32)2)
            return;
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
        loadZX((IROperand*)n.ops().get((u32)1), (u8)'c');
        // Argument 1 moves FIRST: on Win64 it is rdx and argument 0 is rcx, so
        // filling argument 0 would otherwise clobber rcx before it is read.
        _out.appendFormat("\tmov\t%s, rcx\n\tmov\t%s, rax\n",
                          arg1Reg(_win64).cString(), arg0Reg(_win64).cString());
        emitRTCall(String.withCString("_xtc_weak_register"));
        }

    void emitWeakOne(IRInsn* n, String* sym, bool hasResult)
        {
        if (n.ops().count() < (u32)1)
            return;
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
        _out.appendFormat("\tmov\t%s, rax\n", arg0Reg(_win64).cString());
        emitRTCall(sym);
        if (hasResult && n.res() != (IRValue*)0)
            store((u8)'a', n.res());
        }

    void emitAggBuild(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || !isAggTy(n.res().ty()) || !hasSlot(n.res()))
            return;
        IRLayout* l = layoutOf(n.res().ty());
        if (l == (IRLayout*)0)
            return;
        u32 base = slotOf(n.res());
        for (u32 i = (u32)0; i < n.ops().count() && i < l.fieldCount(); i = i + (u32)1)
            {
            u32 fw = fieldWidth(l.typeAt(i));
            if (fw == (u32)0)
                fw = (u32)8;
            if (fw > (u32)8)
                fw = (u32)8;
            loadZX((IROperand*)n.ops().get(i), (u8)'a');
            _out.appendFormat("\tmov\t[rbp-%lu], %s\n", base - fieldOffset(l, i),
                              reg((u8)'a', fw).cString());
            }
        }

    void emitAggExtract(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        IROperand* src = (IROperand*)n.ops().get((u32)0);
        IROperand* ix = (IROperand*)n.ops().get((u32)1);
        if (ix.kind() != (u8)OPK_IMMI)
            return;
        if (src.kind() != (u8)OPK_USE || src.val() == (IRValue*)0 || !hasSlot(src.val()))
            return;
        IRLayout* l = layoutOf(src.val().ty());
        if (l == (IRLayout*)0)
            return;
        u32 addr = slotOf(src.val()) - fieldOffset(l, (u32)ix.imm());
        u32 rw = widthOfValue(n.res());
        _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", reg((u8)'a', rw).cString(), addr);
        store((u8)'a', n.res());
        }

    // The callee comes from the receiver's vtable: [recv] gives the table, and
    // [vtbl + slot*8] the function pointer. Otherwise the same marshalling as a
    // plain call, then an indirect call through r11.
    void emitVTblDispatch(IRFunc* fn, IRInsn* n)
        {
        if (n.ops().count() < (u32)2)
            return;
        IROperand* slotOp = (IROperand*)n.ops().get((u32)1);
        if (slotOp.kind() != (u8)OPK_IMMI)
            return;
        if (_win64)
            {
            emitWin64VTblDispatch(n, slotOp, (IROperand*)0);
            return;
            }
        u32 argEnd = n.ops().count();
        if (argEnd > (u32)2)
            {
            IROperand* last = (IROperand*)n.ops().get(argEnd - (u32)1);
            if (last.kind() == (u8)OPK_USE && last.val() != (IRValue*)0 && isMemTy(last.val().ty()))
                argEnd = argEnd - (u32)1;
            }
        Array* args = new Array();
        args.add((Object*)(IROperand*)n.ops().get((u32)0)); // the receiver is argument 0
        for (u32 i = (u32)2; i < argEnd; i = i + (u32)1)
            args.add(n.ops().get(i));
        Array* ir64 = sysvArgRegs();
        Array* ir32 = sysvArgRegs32();
        // A >16-byte aggregate result is MEMORY class: rdi carries the hidden
        // result pointer, so the receiver and every GP argument shift right by
        // one (the callee prologue shifts identically off hasSret).
        bool vMemRet = n.res() != (IRValue*)0 && returnsSysVMemAgg(n.res().ty());
        // uxkit/033: System V passes integer/pointer arguments past r9 on the
        // STACK, and this path used to marshal only what fitted in registers —
        // every argument from the 7th on (the receiver included) was silently
        // dropped, along with the `sub rsp` that reserves room for them, so the
        // callee read its own caller's leftovers. Only the INDIRECT path was
        // wrong: a class-typed call devirtualises to a direct one, and at -O2+
        // the inliner removes it, so it took a protocol receiver and seven
        // arguments to show at all. Same pre-pass as the direct path, so the
        // two agree by construction.
        Array* sTys = sysvArgTys(args);
        u32 nstack = sysvStackWords(sTys, vMemRet, (Array*)0);
        u32 vResv = ((nstack * (u32)8) + (u32)15) & ~(u32)15; // 16-align
        if (vResv != (u32)0)
            rspReserve(vResv);

        u32 freg = sysvMarshal(args, sTys, vMemRet, ir64, ir32, (Array*)0);
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
        _out.appendCString("\tmov\tr11, [rax]\n"); // the vtable at object+0
        _out.appendFormat("\tmov\tr11, [r11 + %ld]\n", slotOp.imm() * (i32)8);
        _out.appendFormat("\tmov\teax, %lu\n", freg); // al = the vector-argument count
        if (vMemRet && hasSlot(n.res()))              // hidden sret → rdi = &result slot
            _out.appendFormat("\tlea\trdi, [rbp-%lu]\n", slotOf(n.res()));
        _out.appendCString("\tcall\tr11\n");
        // Reclaim the outgoing stack-argument area (uxkit/033 — this path used
        // to reserve none).
        if (vResv != (u32)0)
            rspRelease(vResv);
        if (vMemRet)
            return; // result already written through sret into its slot
        captureResult(n);
        }

    // Protocol dispatch (bug 201): a `Proto*` receiver reaches its method through
    // the per-class ITABLE, whose layout is unit-independent (protocol id + the
    // method's declaration index), so a split build in which each object numbers
    // its vtables from source still agrees. Operands: [recv, protoId(immU),
    // index(immU16), args..., mem]. Marshalling is emitVTblDispatch's verbatim;
    // only the callee resolution differs — an inline walk of the itable
    // (vtable header entry 1 = the (protoId,&table) list, 0-terminated) instead
    // of a fixed vtable slot. arm9 does the same through a runtime helper.
    void emitProtoDispatchX86(IRFunc* fn, IRInsn* n)
        {
        if (n.ops().count() < (u32)3)
            return;
        IROperand* pidOp = (IROperand*)n.ops().get((u32)1);
        IROperand* idxOp = (IROperand*)n.ops().get((u32)2);
        if (idxOp.kind() != (u8)OPK_IMMI)
            return;
        // Under the Microsoft ABI: emitWin64VTblDispatch's marshalling with
        // this walk as the callee (bug 255).
        if (_win64)
            {
            emitWin64VTblDispatch(n, idxOp, pidOp);
            return;
            }
        u32 argEnd = n.ops().count();
        if (argEnd > (u32)3)
            {
            IROperand* last = (IROperand*)n.ops().get(argEnd - (u32)1);
            if (last.kind() == (u8)OPK_USE && last.val() != (IRValue*)0 && isMemTy(last.val().ty()))
                argEnd = argEnd - (u32)1;
            }
        Array* args = new Array();
        args.add((Object*)(IROperand*)n.ops().get((u32)0)); // the receiver is argument 0
        for (u32 i = (u32)3; i < argEnd; i = i + (u32)1)
            args.add(n.ops().get(i));
        Array* ir64 = sysvArgRegs();
        Array* ir32 = sysvArgRegs32();
        bool vMemRet = n.res() != (IRValue*)0 && returnsSysVMemAgg(n.res().ty());
        Array* sTys = sysvArgTys(args);
        u32 nstack = sysvStackWords(sTys, vMemRet, (Array*)0);
        u32 vResv = ((nstack * (u32)8) + (u32)15) & ~(u32)15;
        if (vResv != (u32)0)
            rspReserve(vResv);
        u32 freg = sysvMarshal(args, sTys, vMemRet, ir64, ir32, (Array*)0);
        // ── itable walk: recv -> vtable -> itable(entry 1) -> match protoId -> &table -> [index]
        u32 lbl = _arcLabel;
        _arcLabel = _arcLabel + (u32)1;
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a'); // rax = recv
        _out.appendCString("\tmov\tr11, [rax]\n");        // vtable
        _out.appendCString("\tmov\tr11, [r11 + 8]\n");    // itable ptr (header entry 1)
        _out.appendFormat(".L_it_%lu:\n", lbl);
        _out.appendCString("\tmov\tr10, [r11]\n"); // entry protoId
        _out.appendFormat("\tcmp\tr10d, %lu\n", pidOp.imm() & (u32)$FFFF_FFFF);
        _out.appendFormat("\tje\t.L_ith_%lu\n", lbl);
        _out.appendCString("\ttest\tr10, r10\n");
        _out.appendFormat("\tjz\t.L_itm_%lu\n", lbl); // 0 terminates -> miss
        _out.appendCString("\tadd\tr11, 16\n");
        _out.appendFormat("\tjmp\t.L_it_%lu\n", lbl);
        _out.appendFormat(".L_itm_%lu:\n", lbl);
        _out.appendCString("\txor\tr11d, r11d\n"); // miss: null (a non-optional never misses)
        _out.appendFormat("\tjmp\t.L_itc_%lu\n", lbl);
        _out.appendFormat(".L_ith_%lu:\n", lbl);
        _out.appendCString("\tmov\tr11, [r11 + 8]\n"); // &table
        _out.appendFormat("\tmov\tr11, [r11 + %ld]\n", idxOp.imm() * (i32)8);
        _out.appendFormat(".L_itc_%lu:\n", lbl);
        _out.appendFormat("\tmov\teax, %lu\n", freg); // al = vector-arg count
        if (vMemRet && hasSlot(n.res()))
            _out.appendFormat("\tlea\trdi, [rbp-%lu]\n", slotOf(n.res()));
        _out.appendCString("\tcall\tr11\n");
        if (vResv != (u32)0)
            rspRelease(vResv);
        if (vMemRet)
            return;
        captureResult(n);
        }

    // Protocol dispatch under the Win64 ABI. The marshalling is the direct
    // path's (`emitWin64Call`) — 32-byte shadow store, one POSITIONAL counter
    // spanning integers and floats, a >8-byte struct passed BY REFERENCE into
    // a caller-owned copy, positions 4+ on the stack at [rsp+32] — and the only
    // difference is where the callee comes from: the receiver's vtable rather
    // than a symbol.
    //
    // This was `unsupported: VTblDispatch:win64` — a flat refusal — so a third
    // of UXKit's win64 suite could not be built at all while the same sources
    // built and passed on 0.4 (uxkit bug 034-A). The refusal predates `-A
    // win64` being wired into the shipped driver, which is why nothing noticed:
    // until then this back end was never asked.
    //
    // With `pidOp` set this is a ProtoDispatch instead: `slotOp` is then the
    // method's index in the protocol's table, the arguments start one operand
    // later, and the callee comes from the itable walk emitProtoDispatchX86
    // does, less the vector-arg count the Microsoft ABI does not have.
    void emitWin64VTblDispatch(IRInsn* n, IROperand* slotOp, IROperand* pidOp)
        {
        u32 argFirst = pidOp != (IROperand*)0 ? (u32)3 : (u32)2;
        u32 argEnd = n.ops().count();
        if (argEnd > argFirst)
            {
            IROperand* last = (IROperand*)n.ops().get(argEnd - (u32)1);
            if (last.kind() == (u8)OPK_USE && last.val() != (IRValue*)0 && isMemTy(last.val().ty()))
                argEnd = argEnd - (u32)1;
            }
        Array* args = new Array();
        args.add((Object*)(IROperand*)n.ops().get((u32)0)); // the receiver is argument 0
        for (u32 i = argFirst; i < argEnd; i = i + (u32)1)
            args.add(n.ops().get(i));

        bool bigRet = n.res() != (IRValue*)0 && returnsBigAgg(n.res().ty());
        u32 cpos = bigRet ? (u32)1 : (u32)0;
        u32 wstack = (u32)0;
        u32 copyBytes = (u32)0;
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            {
            String* t = vtblArgTy((IROperand*)args.get(i));
            if (isAggTy(t) && aggSize(layoutOf(t)) > (u32)8)
                copyBytes = copyBytes + ((aggSize(layoutOf(t)) + (u32)15) & ~(u32)15);
            if (cpos >= (u32)4)
                wstack = wstack + (u32)1;
            cpos = cpos + (u32)1;
            }
        u32 copyBase = (u32)32 + wstack * (u32)8;
        u32 resv = ((copyBase + copyBytes) + (u32)15) & ~(u32)15;
        rspReserve(resv);

        Array* ir4 = win64ArgRegs();
        Array* ir4d = win64ArgRegs32();
        u32 pos = bigRet ? (u32)1 : (u32)0;
        u32 sstack = (u32)0;
        u32 copyOff = copyBase;
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            {
            IROperand* a = (IROperand*)args.get(i);
            String* t = vtblArgTy(a);
            if (isAggTy(t) && aggSize(layoutOf(t)) > (u32)8)
                {
                u32 sz = aggSize(layoutOf(t));
                if (hasSlot(a.val()))
                    copyQwords(sz, slotOf(a.val()), copyOff);
                if (pos < (u32)4)
                    {
                    _out.appendFormat("\tlea\t%s, [rsp+%lu]\n",
                                      ((String*)ir4.get(pos)).cString(), copyOff);
                    }
                else
                    {
                    _out.appendFormat("\tlea\trax, [rsp+%lu]\n", copyOff);
                    _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)32 + (u32)8 * sstack);
                    sstack = sstack + (u32)1;
                    }
                copyOff = copyOff + ((sz + (u32)15) & ~(u32)15);
                pos = pos + (u32)1;
                continue;
                }
            // <=8 bytes: by value
            if (isAggTy(t))
                {
                if (pos < (u32)4)
                    {
                    if (hasSlot(a.val()))
                        _out.appendFormat("\tmov\t%s, [rbp-%lu]\n",
                                          ((String*)ir4.get(pos)).cString(), slotOf(a.val()));
                    }
                else if (hasSlot(a.val()))
                    {
                    _out.appendFormat("\tmov\trax, [rbp-%lu]\n", slotOf(a.val()));
                    _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)32 + (u32)8 * sstack);
                    sstack = sstack + (u32)1;
                    }
                pos = pos + (u32)1;
                continue;
                }
            if (CgCommon.isFloatTy(t))
                {
                if (pos < (u32)4)
                    {
                    String* x = String.withCString("xmm");
                    x.appendFormat("%lu", pos);
                    loadF(a, x);
                    // The Win64 ABI wants a floating argument to a VARIADIC
                    // callee in the matching integer register too, which is
                    // where msvcrt's printf reads it (bug 600: doubles printed
                    // 0.0). Slots are positional, so that register is free and
                    // a fixed-argument callee ignores it: always copying needs
                    // no knowledge of the callee.
                    _out.appendFormat("\tmovq\t%s, xmm%lu\n",
                                      ((String*)win64ArgRegs().get(pos)).cString(), pos);
                    }
                else
                    {
                    loadZX(a, (u8)'a');
                    _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)32 + (u32)8 * sstack);
                    sstack = sstack + (u32)1;
                    }
                pos = pos + (u32)1;
                continue;
                }
            if (pos < (u32)4)
                {
                readArgOp(a, (String*)ir4.get(pos), (String*)ir4d.get(pos));
                }
            else
                {
                loadZX(a, (u8)'a');
                _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)32 + (u32)8 * sstack);
                sstack = sstack + (u32)1;
                }
            pos = pos + (u32)1;
            }
        // The callee, from the receiver's vtable. rax is free scratch here —
        // it is not an argument register in this ABI, and every argument above
        // has already been placed.
        if (pidOp != (IROperand*)0)
            {
            u32 lbl = _arcLabel;
            _arcLabel = _arcLabel + (u32)1;
            loadZX((IROperand*)n.ops().get((u32)0), (u8)'a'); // rax = recv
            _out.appendCString("\tmov\tr11, [rax]\n");        // vtable
            _out.appendCString("\tmov\tr11, [r11 + 8]\n");    // itable ptr (header entry 1)
            _out.appendFormat(".L_it_%lu:\n", lbl);
            _out.appendCString("\tmov\tr10, [r11]\n"); // entry protoId
            _out.appendFormat("\tcmp\tr10d, %lu\n", pidOp.imm() & (u32)$FFFF_FFFF);
            _out.appendFormat("\tje\t.L_ith_%lu\n", lbl);
            _out.appendCString("\ttest\tr10, r10\n");
            _out.appendFormat("\tjz\t.L_itm_%lu\n", lbl); // 0 terminates -> miss
            _out.appendCString("\tadd\tr11, 16\n");
            _out.appendFormat("\tjmp\t.L_it_%lu\n", lbl);
            _out.appendFormat(".L_itm_%lu:\n", lbl);
            _out.appendCString("\txor\tr11d, r11d\n"); // miss: null
            _out.appendFormat("\tjmp\t.L_itc_%lu\n", lbl);
            _out.appendFormat(".L_ith_%lu:\n", lbl);
            _out.appendCString("\tmov\tr11, [r11 + 8]\n"); // &table
            _out.appendFormat("\tmov\tr11, [r11 + %ld]\n", slotOp.imm() * (i32)8);
            _out.appendFormat(".L_itc_%lu:\n", lbl);
            }
        else
            {
            loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
            _out.appendCString("\tmov\tr11, [rax]\n"); // the vtable at object+0
            _out.appendFormat("\tmov\tr11, [r11 + %ld]\n", slotOp.imm() * (i32)8);
            }
        if (bigRet && hasSlot(n.res())) // the hidden result pointer
            _out.appendFormat("\tlea\trcx, [rbp-%lu]\n", slotOf(n.res()));
        _out.appendCString("\tcall\tr11\n");
        rspRelease(resv);
        if (bigRet)
            return; // already written through the sret
        captureResult(n);
        }

    // The declared type of a dispatch argument, or null when it has none.
    static String* vtblArgTy(IROperand* a)
        {
        if (a.kind() == (u8)OPK_USE && a.val() != (IRValue*)0)
            return a.val().ty();
        return (String*)0;
        }

    // The same address computation without the call — the code word of
    // `&obj.method`. A null receiver yields 0 rather than faulting, so
    // `&nullDelegate.m` is falsy instead of a crash; an empty slot is already 0
    // in the emitted table, which is what makes an unimplemented `optional`
    // method falsy.
    void emitVTblLoad(IRInsn* n)
        {
        if (n.ops().count() < (u32)2)
            return;
        IROperand* slotOp = (IROperand*)n.ops().get((u32)1);
        if (slotOp.kind() != (u8)OPK_IMMI)
            return;
        if (n.res() == (IRValue*)0 || isMemTy(n.res().ty()))
            return;
        u32 lbl = _arcLabel;
        _arcLabel = _arcLabel + (u32)1;
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
        _out.appendCString("\txor\trdx, rdx\n"); // the default: null
        _out.appendCString("\ttest\trax, rax\n");
        _out.appendFormat("\tjz\t.L_vtl_%lu\n", lbl);
        _out.appendCString("\tmov\trdx, [rax]\n");
        _out.appendFormat("\tmov\trdx, [rdx + %ld]\n", slotOp.imm() * (i32)8);
        _out.appendFormat(".L_vtl_%lu:\n", lbl);
        _out.appendCString("\tmov\trax, rdx\n");
        store((u8)'a', n.res());
        }

    // Take the address of a protocol method (&s.method) through the itable
    // (bug 201). Same unit-independent walk as ProtoDispatch, but STORE the
    // resolved pointer instead of calling it. Null receiver, absent itable, a
    // miss (unimplemented optional), or a null slot all yield null — which is
    // exactly what a `&s.method` null test / respondsTo relies on. rcx is the
    // walk cursor, rdx the result, rax scratch: none is ever a home register
    // (r10/r11 are, so a value homed there across the load survives).
    void emitProtoLoadX86(IRInsn* n)
        {
        if (n.ops().count() < (u32)3)
            return;
        IROperand* pidOp = (IROperand*)n.ops().get((u32)1);
        IROperand* idxOp = (IROperand*)n.ops().get((u32)2);
        if (pidOp.kind() != (u8)OPK_IMMI || idxOp.kind() != (u8)OPK_IMMI)
            return;
        if (n.res() == (IRValue*)0 || isMemTy(n.res().ty()))
            return;
        u32 lbl = _arcLabel;
        _arcLabel = _arcLabel + (u32)1;
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a'); // rax = recv
        _out.appendCString("\txor\tedx, edx\n");        // result default null
        _out.appendCString("\ttest\trax, rax\n");
        _out.appendFormat("\tjz\t.L_pld_%lu\n", lbl);  // null recv
        _out.appendCString("\tmov\trcx, [rax]\n");     // vtable
        _out.appendCString("\tmov\trcx, [rcx + 8]\n"); // itable ptr (header entry 1)
        _out.appendCString("\ttest\trcx, rcx\n");
        _out.appendFormat("\tjz\t.L_pld_%lu\n", lbl); // no itable
        _out.appendFormat(".L_pli_%lu:\n", lbl);
        _out.appendCString("\tmov\trax, [rcx]\n"); // entry protoId
        _out.appendFormat("\tcmp\teax, %lu\n", pidOp.imm() & (u32)$FFFF_FFFF);
        _out.appendFormat("\tje\t.L_plh_%lu\n", lbl);
        _out.appendCString("\ttest\trax, rax\n");
        _out.appendFormat("\tjz\t.L_pld_%lu\n", lbl); // terminator -> miss
        _out.appendCString("\tadd\trcx, 16\n");
        _out.appendFormat("\tjmp\t.L_pli_%lu\n", lbl);
        _out.appendFormat(".L_plh_%lu:\n", lbl);
        _out.appendCString("\tmov\trcx, [rcx + 8]\n");                        // &table
        _out.appendFormat("\tmov\trdx, [rcx + %ld]\n", idxOp.imm() * (i32)8); // method ptr
        _out.appendFormat(".L_pld_%lu:\n", lbl);
        _out.appendCString("\tmov\trax, rdx\n");
        store((u8)'a', n.res());
        }

    // The argument registers are never home registers, so materialising them in
    // order cannot clobber an earlier one.
    void emitMemHelper(IRInsn* n, String* sym)
        {
        if (n.ops().count() < (u32)3)
            return;
        Array* ir64 = _win64 ? win64ArgRegs() : sysvArgRegs();
        Array* ir32 = _win64 ? win64ArgRegs32() : sysvArgRegs32();
        for (u32 i = (u32)0; i < (u32)3; i = i + (u32)1)
            readArgOp((IROperand*)n.ops().get(i), (String*)ir64.get(i), (String*)ir32.get(i));
        emitRTCall(sym);
        }

    static Array* win64ArgRegs32(void)
        {
        Array* a = new Array();
        a.add((Object*)String.withCString("ecx"));
        a.add((Object*)String.withCString("edx"));
        a.add((Object*)String.withCString("r8d"));
        a.add((Object*)String.withCString("r9d"));
        return a;
        }

    // An asm body is emitted verbatim. Homing and address folding are already
    // suppressed for any function containing one, so a body may refer to locals
    // by their fixed rbp-relative slots.
    void emitAsm(IRInsn* n)
        {
        u32 cid = (u32)$FFFF_FFFF;
        for (u32 i = (u32)0; i < n.ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(i);
            if (o.kind() == (u8)OPK_CPOOL)
                {
                cid = o.cid();
                break;
                }
            }
        if (cid == (u32)$FFFF_FFFF || _m == (IRModule*)0 || cid >= _m.consts().count())
            return;
        String* text = resolveAsmLocals(bytesToString((Array*)_m.consts().get(cid)));
        _out.appendCString("\t# inline asm\n");
        // A `;` ends a statement, as the 6502's asm blocks write them, and the
        // x86-64 assembler takes none.
        Array* lines = CgCommon.asmStatements(text);
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            if (t.byteLength() > (u32)0)
                _out.appendFormat("\t%s\n", t.cString());
            }
        _out.appendCString("\t# end inline asm\n");
        }

    String* resolveAsmLocals(String* text)
        {
        String* marker = String.withCString("{{XTLOCAL:");
        if (text.byteIndexOf(marker) == (u32)$FFFF_FFFF)
            return text;
        String* out = String.withCString("");
        u32 i = (u32)0;
        while (i < text.byteLength())
            {
            u32 at = text.byteIndexOf(marker, i);
            if (at == (u32)$FFFF_FFFF)
                {
                out.append(text.substringFromByte(i));
                break;
                }
            out.append(text.substringBytes(i, at - i));
            u32 j = at + marker.byteLength();
            u32 vid = (u32)0;
            while (j < text.byteLength() && text.byteAt(j) >= (u8)'0' && text.byteAt(j) <= (u8)'9')
                {
                vid = vid * (u32)10 + (u32)(text.byteAt(j) - (u8)'0');
                j = j + (u32)1;
                }
            if (j + (u32)1 < text.byteLength() && text.byteAt(j) == (u8)'}')
                j = j + (u32)2;
            IRValue* v = _fn.valueWithId(vid);
            if (v != (IRValue*)0 && hasSlot(v))
                out.appendFormat("rbp-%lu", slotOf(v));
            else
                {
                // A bare `rbp` would put the user's asm on the saved frame
                // pointer. Only pinned locals and __self make markers, so this
                // guards against a compiler bug.
                unsupported(String.withCString("inline asm local with no slot"));
                out.appendCString("rbp");
                }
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

    // ── Inline asm is the user's ─────────────────────────────────────────
    //
    // emitAsm brackets an asm body with `# inline asm` and `# end inline asm`.
    // The text peepholes never see the body: x86HideAsm takes each body out
    // into `bodies`, leaving the two markers side by side, and x86RestoreAsm
    // puts them back. Each pass takes a marker as a barrier: the asm may read
    // or write any register, slot or flag, so no copy is propagated past it,
    // no jump or compare is dropped across it, and no block holding one is
    // copied. withVzeroupper leaves the body as written.
    static bool isAsmMark(String* t)
        {
        return t.equals(String.withCString("# inline asm")) || t.equals(String.withCString("# end inline asm"));
        }

    static Array* x86HideAsm(Array* lines, Array* bodies)
        {
        Array* out = new Array();
        Array* body = (Array*)0;
        for (u32 i = 0; i < lines.count(); i++)
            {
            String* ln = (String*)lines.get(i);
            String* t = ln.trimmed();
            if (body != (Array*)0)
                {
                if (!t.equals(String.withCString("# end inline asm")))
                    {
                    body.add((Object*)ln);
                    continue;
                    }
                bodies.add((Object*)body);
                body = (Array*)0;
                }
            else if (t.equals(String.withCString("# inline asm")))
                body = new Array();
            out.add((Object*)ln);
            }
        if (body != (Array*)0)
            bodies.add((Object*)body);  // unterminated: to the end
        return out;
        }

    // The peepholed lines with each body back after its opening marker; the
    // text as emitted (`orig`) when a marker went missing on the way.
    static Array* x86RestoreAsm(Array* lines, Array* bodies, String* orig)
        {
        Array* out = new Array();
        u32 k = 0;
        for (u32 i = 0; i < lines.count(); i++)
            {
            String* ln = (String*)lines.get(i);
            out.add((Object*)ln);
            if (ln.trimmed().equals(String.withCString("# inline asm")))
                {
                if (k >= bodies.count())
                    return orig.splitOnByte((u8)'\n');
                out.addAll((Array*)bodies.get(k));
                k++;
                }
            }
        if (k != bodies.count())
            return orig.splitOnByte((u8)'\n');
        return out;
        }

    // ── Copy-propagation peephole ────────────────────────────────────────
    //
    // A `mov <scratch>, <reg>` whose value is read once can vanish: the
    // consumer reads the source register directly. This is what turns the
    // stack-machine shape the emitters produce — load a pointer into rax, then
    // dereference rax — into the single memory operand a homed pointer allows.
    //
    // The scratch registers are rax, rcx and rdx, and the soundness argument is
    // that a scratch register is NEVER live INTO a basic block: the back end
    // reloads it before use at every branch target. So the only reads of this
    // definition are on the straight-line path until it is redefined.
    Map* _canon; // a register spelling -> its 64-bit family name
    Map* _views; // a family name -> every spelling of it

    void buildRegTables(void)
        {
        if (_canon != (Map*)0)
            return;
        _canon = new Map();
        _views = new Map();
        addFamily("rax", "rax eax ax al");
        addFamily("rbx", "rbx ebx bx bl");
        addFamily("rcx", "rcx ecx cx cl");
        addFamily("rdx", "rdx edx dx dl");
        addFamily("rsi", "rsi esi si sil");
        addFamily("rdi", "rdi edi di dil");
        addFamily("rbp", "rbp ebp bp bpl");
        addFamily("rsp", "rsp esp sp spl");
        for (u32 n = (u32)8; n <= (u32)15; n = n + (u32)1)
            {
            String* c = String.withCString("r");
            c.appendFormat("%lu", n);
            String* list = String.withCString(c.cString());
            list.appendCString(" ");
            list.append(c);
            list.appendCString("d ");
            list.append(c);
            list.appendCString("w ");
            list.append(c);
            list.appendCString("b");
            addFamily(c.cString(), list.cString());
            }
        }

    void addFamily(string canon, string spellings)
        {
        String* c = String.withCString(canon);
        Array* parts = String.withCString(spellings).splitOnByte((u8)' ');
        Array* views = new Array();
        for (u32 i = (u32)0; i < parts.count(); i = i + (u32)1)
            {
            String* sp = (String*)parts.get(i);
            if (sp.byteLength() == (u32)0)
                continue;
            _canon.set((Hashable*)sp, (Object*)c);
            views.add((Object*)sp);
            }
        _views.set((Hashable*)c, (Object*)views);
        }

    String* canonOf(String* r)
        {
        buildRegTables();
        Object* o = _canon.get((Hashable*)r);
        return o == (Object*)0 ? (String*)0 : (String*)o;
        }

    // Whole-token presence: `r12` must not match inside `r12d`, and `al` must
    // not match inside `flags`.
    static bool mentions(String* s, String* tok)
        {
        // One pass over the bytes (#331): the peephole asks this of every later
        // line for every register view, and a byteIndexOf per try cost more
        // than the scan. As before, a match inside a longer word resumes the
        // search after that match.
        u32 n = tok.byteLength();
        u32 len = s.byteLength();
        if (n > (u32)0)
            {
            if (n > len)
                return false;
            u8* h = s.cString();
            u8* p = tok.cString();
            u8 first = p[(u32)0];
            u32 at = (u32)0;
            while (at + n <= len)
                {
                if (h[at] != first)
                    {
                    at = at + (u32)1;
                    continue;
                    }
                u32 j = (u32)1;
                while (j < n && h[at + j] == p[j])
                    j = j + (u32)1;
                if (j < n)
                    {
                    at = at + (u32)1;
                    continue;
                    }
                u32 e = at + n;
                u8 before = at > (u32)0 ? h[at - (u32)1] : (u8)' ';
                u8 after = e < len ? h[e] : (u8)' ';
                if (!isWordChar(before) && !isWordChar(after))
                    return true;
                at = e;
                }
            return false;
            }
        u32 at = s.byteIndexOf(tok);
        while (at != (u32)$FFFF_FFFF)
            {
            u32 e = at + tok.byteLength();
            u8 before = at > (u32)0 ? s.byteAt(at - (u32)1) : (u8)' ';
            u8 after = e < s.byteLength() ? s.byteAt(e) : (u8)' ';
            if (!isWordChar(before) && !isWordChar(after))
                return true;
            at = s.byteIndexOf(tok, e);
            }
        return false;
        }

    static bool isWordChar(u8 c)
        {
        return (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'_';
        }

    static String* substTok(String* s, String* from, String* to)
        {
        String* out = String.withCString("");
        u32 i = (u32)0;
        while (i < s.byteLength())
            {
            u32 at = s.byteIndexOf(from, i);
            if (at == (u32)$FFFF_FFFF)
                {
                out.append(s.substringFromByte(i));
                break;
                }
            u32 e = at + from.byteLength();
            u8 before = at > (u32)0 ? s.byteAt(at - (u32)1) : (u8)' ';
            u8 after = e < s.byteLength() ? s.byteAt(e) : (u8)' ';
            out.append(s.substringBytes(i, at - i));
            if (!isWordChar(before) && !isWordChar(after))
                out.append(to);
            else
                out.append(from);
            i = e;
            }
        return out;
        }

    // A line split into its operands with the MNEMONIC appended last
    // (takeMnem removes it), or null for a label, directive, comment or blank.
    // Operands split on ", " — this back end never emits a comma inside a
    // `[base + idx*scale]` operand. The mnemonic used to come back through a
    // `String**` out-parameter, which leaked it on every line (see Arm64's
    // parseAsmLine).
    // parseLine, remembered per line text while copy propagation runs
    // (#333): its scans parse the same lines again and again. A copy goes
    // out, because callers take the mnemonic off the end (takeMnem).
    static Map* _parseMemo;
    static Array* _parseNone;

    static Array* parseLine(String* line)
        {
        if (_parseMemo == (Map*)0)
            return parseLineNow(line);
        Array* got = (Array*)_parseMemo.get((Hashable*)line);
        if (got == (Array*)0)
            {
            got = parseLineNow(line);
            _parseMemo.set((Hashable*)line, got == (Array*)0 ? (Object*)_parseNone : (Object*)got);
            }
        if (got == (Array*)0 || got == _parseNone)
            return (Array*)0;
        Array* copy = new Array();
        for (u32 i = (u32)0; i < got.count(); i = i + (u32)1)
            copy.add(got.get(i));
        return copy;
        }

    static Array* parseLineNow(String* line)
        {
        String* t = line.trimmed();
        if (t.byteLength() == (u32)0 || t.hasSuffix(String.withCString(":")) || t.hasPrefix(String.withCString(".")) || t.hasPrefix(String.withCString("#")))
            return (Array*)0;
        u32 sp = t.indexOfByte((u8)' ');
        u32 tb = t.indexOfByte((u8)'\t');
        if (tb < sp)
            sp = tb;
        Array* ops = new Array();
        if (sp == (u32)$FFFF_FFFF)
            {
            ops.add((Object*)t);
            return ops;
            }
        Array* raw = t.substringFromByte(sp + (u32)1).trimmed().splitOnByte((u8)',');
        for (u32 i = (u32)0; i < raw.count(); i = i + (u32)1)
            ops.add((Object*)((String*)raw.get(i)).trimmed());
        ops.add((Object*)t.substringBytes((u32)0, sp));
        return ops;
        }

    // The mnemonic parseLine appended, removed from the operands.
    static String* takeMnem(Array* ops)
        {
        if (ops == (Array*)0 || ops.count() == (u32)0)
            return (String*)0;
        String* m = (String*)ops.get(ops.count() - (u32)1);
        ops.removeAt(ops.count() - (u32)1);
        return m;
        }

    static bool inWordList(string list, String* m)
        {
        String* hay = String.withCString(" ");
        hay.appendCString(list);
        hay.appendCString(" ");
        String* needle = String.withCString(" ");
        needle.append(m);
        needle.appendCString(" ");
        return hay.byteIndexOf(needle) != (u32)$FFFF_FFFF;
        }

    // Mnemonics whose operand 0 is a written destination register.
    static bool writesOp0(String* m)
        {
        return inWordList("mov movzx movsx movsxd lea vmovd add sub imul and or xor neg not sar shl shr inc dec cmove cmovne cmovl cmovg cmovle cmovge cmovb cmova cmovbe cmovae", m);
        }

    // Control transfers — a scratch register is dead out past them.
    static bool isCtrl(String* m)
        {
        return m.hasPrefix(String.withCString("j")) || m.equals(String.withCString("call")) || m.equals(String.withCString("ret"));
        }

    // Mnemonics with IMPLICIT rax/rdx clobbers, invisible in the operand list —
    // a hard barrier for a scan that reasons only about explicit operands.
    static bool implicitClobber(String* m)
        {
        return inWordList("div idiv mul cqo cdq cwd cdqe cbw cwde", m);
        }

    // A variable shift's count MUST be cl, so a `mov cl, r` feeding one cannot
    // be forwarded — `shl eax, r12b` is not an instruction.
    static bool isShift(String* m)
        {
        return inWordList("shl shr sar sal rol ror rcl rcr", m);
        }


    // ── lea peephole ─────────────────────────────────────────────────────
    // Two rewrites over a function's finished text (the reference's
    // peepholeLea:):
    //
    //   mov  a, b ; add a, c|k   ->  lea a, [b+c|k]     (sub a, k: [b-k])
    //   <32-bit write to r> ; mov r, r   ->  the mov dropped
    //
    // The first keeps b live without the copy's extra instruction: C perlin's
    // perm lookups spelt each `perm[X] + Y` that way, six an octave. It is
    // only taken when nothing reads the add's flags before an instruction that
    // sets them again (lea sets none). The second: a 32-bit write already
    // clears the upper half, so the zero-extending `mov edi, edi` after
    // `add edi, r9d` does nothing. rsp and rbp are left alone.
    static String* leaReg64(String* r)
        {
        string n32 = "eax ebx ecx edx esi edi r8d r9d r10d r11d r12d r13d r14d r15d";
        string n64 = "rax rbx rcx rdx rsi rdi r8 r9 r10 r11 r12 r13 r14 r15";
        Array* a32 = String.withCString(n32).splitOnByte((u8)' ');
        Array* a64 = String.withCString(n64).splitOnByte((u8)' ');
        for (u32 i = (u32)0; i < a32.count(); i = i + (u32)1)
            {
            if (r.equals((String*)a32.get(i)) || r.equals((String*)a64.get(i)))
                return (String*)a64.get(i);
            }
        return (String*)0;
        }

    static bool leaIs32(String* r)
        {
        return r.hasPrefix(String.withCString("e")) || r.hasSuffix(String.withCString("d"));
        }

    // A decimal immediate (what both back ends print), into *k.
    static bool leaImm(String* o, i64* k)
        {
        u32 n = o.byteLength();
        u32 i = (u32)0;
        if (n == (u32)0)
            return false;
        bool neg = o.byteAt((u32)0) == (u8)'-';
        if (neg)
            i = (u32)1;
        if (i >= n || n - i > (u32)10)
            return false;
        i64 v = (i64)0;
        for (u32 j = i; j < n; j = j + (u32)1)
            {
            u8 c = o.byteAt(j);
            if (c < (u8)'0' || c > (u8)'9')
                return false;
            v = v * (i64)10 + (i64)(c - (u8)'0');
            }
        *k = neg ? (i64)0 - v : v;
        return true;
        }

    // The mnemonic and the two operands of an instruction line, or 0.
    static Array* leaSplit(String* line)
        {
        String* t = line.trimmed();
        u32 tab = t.indexOfByte((u8)9);
        if (tab == String.notFound())
            return (Array*)0;
        Array* ops = t.substringFromByte(tab + (u32)1).splitOnByte((u8)',');
        if (ops.count() != (u32)2)
            return (Array*)0;
        Array* r = new Array();
        r.add((Object*)t.substringBytes((u32)0, tab));
        r.add((Object*)((String*)ops.get((u32)0)).trimmed());
        r.add((Object*)((String*)ops.get((u32)1)).trimmed());
        return r;
        }

    // Whether the flags an instruction at lines[from - 1] sets are read
    // before they are set again: a label, or 64 lines with neither, counts as
    // read.
    static bool leaFlagsRead(Array* lines, u32 from)
        {
        string setters = "cmp test add sub and or xor neg imul ucomiss ucomisd comiss comisd vucomiss vucomisd vcomiss vcomisd call ret jmp";
        for (u32 j = from; j < lines.count() && j < from + (u32)64; j = j + (u32)1)
            {
            String* t = ((String*)lines.get(j)).trimmed();
            if (t.hasSuffix(String.withCString(":")) || isAsmMark(t))
                return true;
            if (t.byteLength() == (u32)0 || t.hasPrefix(String.withCString(".")) || t.hasPrefix(String.withCString("#")))
                continue;
            u32 tab = t.indexOfByte((u8)9);
            String* m = tab == String.notFound() ? t : t.substringBytes((u32)0, tab);
            if (vexIn(m, setters))
                return false;
            if (m.hasPrefix(String.withCString("j")) || m.hasPrefix(String.withCString("set"))
                || m.hasPrefix(String.withCString("cmov")) || m.equals(String.withCString("adc"))
                || m.equals(String.withCString("sbb")) || m.equals(String.withCString("rcl"))
                || m.equals(String.withCString("rcr")) || m.equals(String.withCString("pushf"))
                || m.equals(String.withCString("lahf")))
                return true;
            }
        return true;
        }

    // The function's text as one line list through the peephole chain
    // (#333): each pass split the text and joined it again.
    static String* x86JoinLines(Array* lines)
        {
        String* out = String.withCString("");
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            if (i > (u32)0)
                out.appendCString("\n");
            out.append((String*)lines.get(i));
            }
        return out;
        }

    Array* peepholeLeaLines(Array* lines)
        {
        string writes32 = "mov movzx movsx add sub and or xor imul lea shl shr sar neg not inc dec";
        Array* out = new Array();
        bool lastIsInsn = false;
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* line = (String*)lines.get(i);
            Array* sp = leaSplit(line);
            if (sp == (Array*)0)
                {
                out.add((Object*)line);
                lastIsInsn = false;
                continue;
                }
            String* mn = (String*)sp.get((u32)0);
            String* a = (String*)sp.get((u32)1);
            String* b = (String*)sp.get((u32)2);
            // mov r, r after a 32-bit write of r.
            if (mn.equals(String.withCString("mov")) && a.equals(b) && leaReg64(a) != (String*)0 && leaIs32(a) && lastIsInsn)
                {
                Array* pv = leaSplit((String*)out.get(out.count() - (u32)1));
                if (pv != (Array*)0 && ((String*)pv.get((u32)1)).equals(a) && vexIn((String*)pv.get((u32)0), writes32))
                    continue;
                }
            // mov a, b ; add a, c|k
            String* a64 = leaReg64(a);
            String* b64 = leaReg64(b);
            Array* nx = i + (u32)1 < lines.count() ? leaSplit((String*)lines.get(i + (u32)1)) : (Array*)0;
            if (mn.equals(String.withCString("mov")) && a64 != (String*)0 && b64 != (String*)0 && !a.equals(b)
                && leaIs32(a) == leaIs32(b) && nx != (Array*)0 && ((String*)nx.get((u32)1)).equals(a))
                {
                String* nm = (String*)nx.get((u32)0);
                String* n1 = (String*)nx.get((u32)2);
                bool add = nm.equals(String.withCString("add"));
                if ((add || nm.equals(String.withCString("sub"))) && !leaFlagsRead(lines, i + (u32)2))
                    {
                    String* addr = (String*)0;
                    i64 k = (i64)0;
                    String* c64 = leaReg64(n1);
                    if (add && c64 != (String*)0 && leaIs32(n1) == leaIs32(a))
                        addr = String.withFormat("%s+%s", b64.cString(), n1.equals(a) ? b64.cString() : c64.cString());
                    else if (leaImm(n1, &k))
                        {
                        i64 off = add ? k : (i64)0 - k;
                        if (off != (i64)0 && off > (i64)-2147483648 && off < (i64)2147483648)
                            {
                            addr = String.withFormat(off < (i64)0 ? "%s-" : "%s+", b64.cString());
                            addr.append(String.withI64(off < (i64)0 ? (i64)0 - off : off));
                            }
                        }
                    if (addr != (String*)0)
                        {
                        out.add((Object*)String.withFormat("\tlea\t%s, [%s]", a.cString(), addr.cString()));
                        lastIsInsn = true;
                        i = i + (u32)1;
                        continue;
                        }
                    }
                }
            out.add((Object*)line);
            lastIsInsn = true;
            }
        return out;
        }

    // ── Fallthrough peephole ─────────────────────────────────────────────
    //
    // Drop `jmp L` when L is the very next label, and invert a conditional
    // whose TAKEN target is next so the fall-through is the other side. This
    // back end had no such pass: every block ended in a taken branch even when
    // its target immediately followed, so mem_copy's vectorised body carried
    // `jmp .L_main_bb_7_for_body_vu1` as one instruction in five. arm64 has
    // had this since it was written.
    String* ftInvert(String* cc)
        {
        if (cc.equals(String.withCString("e")))   return String.withCString("ne");
        if (cc.equals(String.withCString("ne")))  return String.withCString("e");
        if (cc.equals(String.withCString("z")))   return String.withCString("nz");
        if (cc.equals(String.withCString("nz")))  return String.withCString("z");
        if (cc.equals(String.withCString("b")))   return String.withCString("ae");
        if (cc.equals(String.withCString("ae")))  return String.withCString("b");
        if (cc.equals(String.withCString("be")))  return String.withCString("a");
        if (cc.equals(String.withCString("a")))   return String.withCString("be");
        if (cc.equals(String.withCString("l")))   return String.withCString("ge");
        if (cc.equals(String.withCString("ge")))  return String.withCString("l");
        if (cc.equals(String.withCString("le")))  return String.withCString("g");
        if (cc.equals(String.withCString("g")))   return String.withCString("le");
        if (cc.equals(String.withCString("s")))   return String.withCString("ns");
        if (cc.equals(String.withCString("ns")))  return String.withCString("s");
        if (cc.equals(String.withCString("c")))   return String.withCString("nc");
        if (cc.equals(String.withCString("nc")))  return String.withCString("c");
        if (cc.equals(String.withCString("o")))   return String.withCString("no");
        if (cc.equals(String.withCString("no")))  return String.withCString("o");
        if (cc.equals(String.withCString("p")))   return String.withCString("np");
        if (cc.equals(String.withCString("np")))  return String.withCString("p");
        return (String*)0;
        }

    // The label a line declares, or 0.
    String* ftLabelOf(String* ln)
        {
        String* t = ln.trimmed();
        if (t.byteLength() < (u32)2)
            return (String*)0;
        if (t.byteAt(t.byteLength() - (u32)1) != (u8)':')
            return (String*)0;
        return t.substringToByte(t.byteLength() - (u32)1);
        }

    // The next line that is neither blank nor a directive: .p2align sits
    // between a jump and the label it falls into once loop heads are aligned.
    i32 ftNextReal(Array* lines, u32 i)
        {
        for (u32 j = i + (u32)1; j < lines.count(); j = j + (u32)1)
            {
            String* t = ((String*)lines.get(j)).trimmed();
            if (t.byteLength() == (u32)0)
                continue;
            if (t.hasPrefix(String.withCString(".p2align")))
                continue;
            if (t.hasPrefix(String.withCString("#")) && !isAsmMark(t))
                continue;
            return (i32)j;
            }
        return (i32)-1;
        }

    // The target of `jmp X`, or 0 when the line is not an unconditional jump.
    String* ftJmpTarget(String* t)
        {
        if (!t.hasPrefix(String.withCString("jmp")))
            return (String*)0;
        if (t.byteLength() < (u32)5)
            return (String*)0;
        u8 c = t.byteAt((u32)3);
        if (c != (u8)'\t' && c != (u8)' ')
            return (String*)0;
        return t.substringFromByte((u32)4).trimmed();
        }

    // A function that used ymm leaves the upper halves dirty, and SSE code after
    // it (any callee, any caller) pays a state transition on every Intel part
    // before Skylake and a false dependency on later ones. `vzeroupper` before
    // each way out (a call, a return, a jump to another function) is the rule
    // every compiler follows; done as a pass over the finished text so no call
    // site has to remember it. Functions with no ymm or zmm are returned unchanged.
    String* withVzeroupper(String* text, bool avx, bool vexAll)
        {
        // zmm too: a 512-bit register dirties the same upper state. A
        // function's AVX clone takes the VEX forms even with no wide register
        // (a scalar float loop, 2026-10-25): their three operands save the
        // copy a destructive SSE op needs. So does every function of a build
        // for one AVX level (vexAll: -mavx2, -msimd=avx512), whose fused
        // multiply-adds are VEX already: its scalar code was legacy SSE beside
        // them. Such a function needs no vzeroupper unless it has a wide
        // register itself.
        bool wide = avx || text.contains(String.withCString("ymm")) || text.contains(String.withCString("zmm"));
        if (!wide && !vexAll)
            return text;
        Array* lines = text.splitOnByte((u8)'\n');
        String* out = String.withCString("");
        bool inAsm = false;
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* line = (String*)lines.get(i);
            String* t = line.trimmed();
            // An inline-asm body as written.
            if (t.equals(String.withCString("# inline asm")))
                inAsm = true;
            else if (t.equals(String.withCString("# end inline asm")))
                inAsm = false;
            if (inAsm || isAsmMark(t))
                {
                out.append(line);
                out.appendCString("\n");
                continue;
                }
            bool exitInsn = t.hasPrefix(String.withCString("call\t")) || t.hasPrefix(String.withCString("call "))
                            || t.equals(String.withCString("ret"))
                            || (t.hasPrefix(String.withCString("jmp\t")) && !t.hasPrefix(String.withCString("jmp\t.")));
            if (exitInsn && wide)
                out.appendCString("\tvzeroupper\n");
            // ...and no legacy movd/movq between an xmm and a GPR: a legacy
            // write to an xmm whose upper ymm half is live merges with it, and
            // the AVX2 md5 ran 22x slower than its SSE build on a Zen 3 for
            // that (the message words are broadcast through movd). The VEX
            // forms do not merge. Only the xmm-and-GPR/memory form: one xmm.
            if (t.hasPrefix(String.withCString("movd\t")) || (t.hasPrefix(String.withCString("movq\t")) && xmmCount(t) == (u32)1))
                {
                out.appendCString("\tv");
                out.append(t);
                out.appendCString("\n");
                continue;
                }
            // The same for the rest of the legacy SSE an AVX function's scalar
            // and xmm code uses: a legacy write merges with the live upper half
            // on a Zen 3 (AVX2 mandelbrot 259 ms against SSE 167). As the
            // reference's vexFormOf:.
            // `movaps d, a` then `op d, b` is one `vop d, a, b`: the copy a
            // destructive SSE op needed, gone. As the reference.
            if (i + (u32)1 < lines.count())
                {
                String* fused = vexFold(t, ((String*)lines.get(i + (u32)1)).trimmed());
                if (fused != (String*)0)
                    {
                    out.appendCString("\t");
                    out.append(fused);
                    out.appendCString("\n");
                    i = i + (u32)1;
                    continue;
                    }
                }
            String* vex = vexFormOf(t);
            if (vex != (String*)0)
                {
                out.appendCString("\t");
                out.append(vex);
                out.appendCString("\n");
                continue;
                }
            out.append(line);
            out.appendCString("\n");
            }
        if (out.hasSuffix(String.withCString("\n\n")))
            out = out.substringBytes((u32)0, out.byteLength() - (u32)1);
        return out;
        }

    static bool vexIn(String* mn, string list)
        {
        String* l = String.withCString(list);
        Array* names = l.splitOnByte((u8)' ');
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            if (((String*)names.get(i)).equals(mn))
                return true;
        return false;
        }

    static bool vexXmm(String* o)
        {
        return o.hasPrefix(String.withCString("xmm")) && o.byteLength() <= (u32)5;
        }

    static bool vexMem(String* o)
        {
        return o.indexOfByte((u8)'[') != String.notFound();
        }

    // A legacy SSE instruction's VEX form, for an AVX function, or null when
    // it has none here: a destructive `op a, b` is `vop a, a, b`, a move or a
    // compare keeps its operands. As the reference's vexFormOf:.
    // `movaps d, a` (two xmm registers) and then a destructive `op d, b` as one
    // `vop d, a, b`, or 0. b that is d itself reads the copied a. A scalar
    // load `movss d, [m]` then `addss d, b` is not merged: the three-operand
    // form takes memory only as its second source, so `vaddss d, b, [m]`
    // computes b + m, and with two NaNs that returns b's where the loop's
    // m + b returns m's (#767). As the reference's vexFold.
    String* vexFold(String* mv, String* nx)
        {
        if (!mv.hasPrefix(String.withCString("movaps\t")))
            return (String*)0;
        Array* mo = mv.substringFromByte((u32)7).splitOnByte((u8)',');
        if (mo.count() != (u32)2)
            return (String*)0;
        String* d = ((String*)mo.get((u32)0)).trimmed();
        String* a = ((String*)mo.get((u32)1)).trimmed();
        if (!vexXmm(d) || !vexXmm(a) || d.equals(a))
            return (String*)0;
        u32 tab = (u32)0;
        while (tab < nx.byteLength() && nx.byteAt(tab) != (u8)9)
            tab = tab + (u32)1;
        if (tab >= nx.byteLength())
            return (String*)0;
        String* mn = nx.substringBytes((u32)0, tab);
        if (!vexIn(mn, "addss subss mulss divss addsd subsd mulsd divsd minss maxss minsd maxsd addps subps mulps divps addpd subpd mulpd divpd minps maxps minpd maxpd xorps xorpd andps andpd andnps andnpd orps orpd"))
            return (String*)0;
        String* rest = nx.substringFromByte(tab + (u32)1);
        u32 comma = (u32)0;
        while (comma < rest.byteLength() && rest.byteAt(comma) != (u8)',')
            comma = comma + (u32)1;
        if (comma >= rest.byteLength())
            return (String*)0;
        String* o0 = rest.substringBytes((u32)0, comma).trimmed();
        String* o1 = rest.substringFromByte(comma + (u32)1).trimmed();
        if (!o0.equals(d) || o1.contains(String.withCString(",")))
            return (String*)0;
        if (o1.equals(d))
            o1 = a;
        return String.withFormat("v%s\t%s, %s, %s", mn.cString(), d.cString(), a.cString(), o1.cString());
        }

    String* vexFormOf(String* t)
        {
        u32 tab = t.indexOfByte((u8)9);
        if (tab == String.notFound())
            return (String*)0;
        String* mn = t.substringBytes((u32)0, tab);
        String* rest = t.substringFromByte(tab + (u32)1);
        Array* ops = new Array();
        i32 depth = (i32)0;
        u32 from = (u32)0;
        for (u32 i = (u32)0; i < rest.byteLength(); i = i + (u32)1)
            {
            u8 c = rest.byteAt(i);
            if (c == (u8)'[')
                depth = depth + (i32)1;
            else if (c == (u8)']')
                depth = depth - (i32)1;
            else if (c == (u8)',' && depth == (i32)0)
                {
                ops.add((Object*)rest.substringBytes(from, i - from).trimmed());
                from = i + (u32)1;
                }
            }
        ops.add((Object*)rest.substringFromByte(from).trimmed());
        String* o0 = (String*)ops.get((u32)0);
        String* o1 = ops.count() > (u32)1 ? (String*)ops.get((u32)1) : (String*)0;
        String* o2 = ops.count() > (u32)2 ? (String*)ops.get((u32)2) : (String*)0;
        if ((mn.equals(String.withCString("movss")) || mn.equals(String.withCString("movsd"))) && ops.count() == (u32)2)
            {
            if (vexXmm(o0) && vexXmm(o1))
                return String.withFormat("v%s\t%s, %s, %s", mn.cString(), o0.cString(), o0.cString(), o1.cString());
            if ((vexXmm(o0) && vexMem(o1)) || (vexMem(o0) && vexXmm(o1)))
                return String.withFormat("v%s\t%s, %s", mn.cString(), o0.cString(), o1.cString());
            return (String*)0;
            }
        if (ops.count() == (u32)2 && vexXmm(o0)
            && vexIn(mn, "addss subss mulss divss addsd subsd mulsd divsd minss maxss minsd maxsd sqrtss sqrtsd cvtss2sd cvtsd2ss cvtsi2ss cvtsi2sd addps subps mulps divps addpd subpd mulpd divpd minps maxps minpd maxpd xorps xorpd andps andpd andnps andnpd orps orpd unpcklps unpcklpd unpckhps unpckhpd pxor por pand paddd paddq psubd psubq"))
            return String.withFormat("v%s\t%s, %s, %s", mn.cString(), o0.cString(), o0.cString(), o1.cString());
        if (mn.equals(String.withCString("shufps")) && ops.count() == (u32)3 && vexXmm(o0))
            return String.withFormat("vshufps\t%s, %s, %s, %s", o0.cString(), o0.cString(), o1.cString(), o2.cString());
        if (mn.equals(String.withCString("pshufd")) && ops.count() == (u32)3 && vexXmm(o0))
            return String.withFormat("vpshufd\t%s, %s, %s", o0.cString(), o1.cString(), o2.cString());
        if (ops.count() == (u32)2 && (vexXmm(o0) || vexXmm(o1))
            && vexIn(mn, "movaps movups movdqa movdqu ucomiss ucomisd comiss comisd cvttss2si cvttsd2si sqrtps sqrtpd cvtdq2ps"))
            return String.withFormat("v%s\t%s, %s", mn.cString(), o0.cString(), o1.cString());
        return (String*)0;
        }

    // How many xmm registers a line names.
    static u32 xmmCount(String* t)
        {
        u32 n = (u32)0;
        for (u32 i = (u32)0; i + (u32)3 <= t.byteLength(); i = i + (u32)1)
            if (t.byteAt(i) == (u8)'x' && t.byteAt(i + (u32)1) == (u8)'m' && t.byteAt(i + (u32)2) == (u8)'m')
                n = n + (u32)1;
        return n;
        }

    // `sub r, 1 ; cmp r, 0 ; jbe L`: the arithmetic already set ZF and SF
    // from r, so the compare goes (#41, the insertion sort's exit test). Only
    // jumps that read ZF or SF qualify, as `cmp r, 0` and `test r, r` leave CF
    // and OF clear where the arithmetic may not: je/jne/js/jns keep their
    // condition, and jbe/ja (r == 0 / r != 0 against zero) become je/jne. The
    // line after the jump and the jump's target must not read the flags. As
    // the reference's peepholeFlags.
    static String* flagCcOf(String* cc)
        {
        if (cc.equals(String.withCString("e")) || cc.equals(String.withCString("ne")) || cc.equals(String.withCString("z"))
            || cc.equals(String.withCString("nz")) || cc.equals(String.withCString("s")) || cc.equals(String.withCString("ns")))
            return cc;
        if (cc.equals(String.withCString("be")))
            return String.withCString("e");
        if (cc.equals(String.withCString("a")))
            return String.withCString("ne");
        return (String*)0;
        }

    static bool readsFlags(String* t)
        {
        return (t.hasPrefix(String.withCString("j")) && !t.hasPrefix(String.withCString("jmp"))) || t.hasPrefix(String.withCString("set"))
            || t.hasPrefix(String.withCString("cmov")) || t.hasPrefix(String.withCString("adc")) || t.hasPrefix(String.withCString("sbb"))
            || t.hasPrefix(String.withCString("rcl")) || t.hasPrefix(String.withCString("rcr")) || isAsmMark(t);
        }

    // The first instruction at or after line from, past blanks, directives
    // and labels; "" at the end.
    static String* flFirstReal(Array* lines, u32 from)
        {
        for (u32 j = from; j < lines.count(); j = j + (u32)1)
            {
            String* u = ((String*)lines.get(j)).trimmed();
            if (isAsmMark(u))
                return u;
            if (u.byteLength() == (u32)0 || u.hasPrefix(String.withCString("#")) || u.hasPrefix(String.withCString("."))
                || u.byteAt(u.byteLength() - (u32)1) == (u8)':')
                continue;
            return u;
            }
        return String.withCString("");
        }

    static i32 flTab(String* t)
        {
        for (u32 q = (u32)0; q < t.byteLength(); q = q + (u32)1)
            if (t.byteAt(q) == (u8)'\t')
                return (i32)q;
        return (i32)-1;
        }

    Array* peepholeFlagsLines(Array* lines)
        {
        Map* at = new Map();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            if (t.byteLength() > (u32)3 && t.hasPrefix(String.withCString(".L")) && t.byteAt(t.byteLength() - (u32)1) == (u8)':')
                at.set((Hashable*)t.substringToByte(t.byteLength() - (u32)1), (Object*)Number.with(i));
            }
        for (u32 i = (u32)1; i + (u32)2 < lines.count(); i = i + (u32)1)
            {
            String* c = ((String*)lines.get(i)).trimmed();
            String* reg = (String*)0;
            if (c.hasPrefix(String.withCString("cmp\t")) && c.hasSuffix(String.withCString(", 0")) && c.byteLength() > (u32)7)
                reg = c.substringBytes((u32)4, c.byteLength() - (u32)7);
            else if (c.hasPrefix(String.withCString("test\t")))
                {
                String* o = c.substringFromByte((u32)5);
                i32 cm = (i32)-1;
                for (u32 q = (u32)0; q + (u32)1 < o.byteLength() && cm < (i32)0; q = q + (u32)1)
                    if (o.byteAt(q) == (u8)',' && o.byteAt(q + (u32)1) == (u8)' ')
                        cm = (i32)q;
                if (cm > (i32)0)
                    {
                    String* o0 = o.substringToByte((u32)cm);
                    String* o1 = o.substringFromByte((u32)cm + (u32)2);
                    if (o0.equals(o1))
                        reg = o0;
                    }
                }
            if (reg == (String*)0 || reg.byteLength() == (u32)0 || reg.contains(String.withCString("[")) || reg.contains(String.withCString(" ")))
                continue;
            String* a = ((String*)lines.get(i - (u32)1)).trimmed();
            i32 tab = flTab(a);
            if (tab < (i32)0)
                continue;
            String* mn = a.substringToByte((u32)tab);
            String* ops = a.substringFromByte((u32)tab + (u32)1);
            bool arith = mn.equals(String.withCString("sub")) || mn.equals(String.withCString("add")) || mn.equals(String.withCString("and"))
                || mn.equals(String.withCString("or")) || mn.equals(String.withCString("xor"));
            bool unary = mn.equals(String.withCString("inc")) || mn.equals(String.withCString("dec"));
            String* rp = String.withCString("");
            rp.append(reg);
            rp.appendCString(", ");
            if (!((arith && ops.hasPrefix(rp)) || (unary && ops.equals(reg))))
                continue;
            String* j = ((String*)lines.get(i + (u32)1)).trimmed();
            i32 jt = flTab(j);
            if (!j.hasPrefix(String.withCString("j")) || j.hasPrefix(String.withCString("jmp")) || jt < (i32)0)
                continue;
            String* cc2 = flagCcOf(j.substringBytes((u32)1, (u32)jt - (u32)1));
            String* target = j.substringFromByte((u32)jt + (u32)1).trimmed();
            Object* ti = at.get((Hashable*)target);
            if (cc2 == (String*)0 || ti == (Object*)0)
                continue;
            if (readsFlags(flFirstReal(lines, i + (u32)2)) || readsFlags(flFirstReal(lines, ((Number*)ti).asU32() + (u32)1)))
                continue;
            String* nl = String.withCString("\tj");
            nl.append(cc2);
            nl.appendCString("\t");
            nl.append(target);
            lines.set(i + (u32)1, (Object*)nl);
            lines.removeAt(i);
            }
        return lines;
        }

    // A `jmp L` whose target block is short and itself ends in a `jmp` is
    // replaced by a copy of that block (#41, #42): the block order is a
    // reverse postorder, so a loop's latch often sits after an arm that
    // reaches it and the common path took two jumps a trip (sieve's `jmp
    // join` then join's `jmp for_body`). After register allocation the copy
    // is exact. At most TAILDUP_MAX instructions, no label inside, only `.loc`
    // among its directives, no jump to a numeric (asm) label, a final `jmp`
    // elsewhere than itself; a jump inside
    // the block it targets is left alone, and copies are not copied again.
    // As the reference's peepholeTailDup.
    Array* peepholeTailDupLines(Array* lines)
        {
        Map* at = new Map();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            if (t.byteLength() > (u32)3 && t.hasPrefix(String.withCString(".L")) && t.byteAt(t.byteLength() - (u32)1) == (u8)':')
                at.set((Hashable*)t.substringToByte(t.byteLength() - (u32)1), (Object*)Number.with(i));
            }
        Array* out = new Array();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            Array* body = (Array*)0;
            if (t.hasPrefix(String.withCString("jmp\t")))
                {
                String* L = t.substringFromByte((u32)4).trimmed();
                Object* li = at.get((Hashable*)L);
                if (li != (Object*)0)
                    body = tdBlock(lines, ((Number*)li).asU32(), L, i);
                }
            if (body == (Array*)0)
                {
                body = new Array();
                body.add(lines.get(i));
                }
            // A copied block's lines are new strings: a later pass that
            // rewrote one in place must not reach the original as well.
            bool copied = body.count() > (u32)1 || body.get((u32)0) != lines.get(i);
            for (u32 k = (u32)0; k < body.count(); k = k + (u32)1)
                out.add(copied ? (Object*)String.withString((String*)body.get(k)) : body.get(k));
            }
        return out;
        }

    // The lines of the block at label line li, for peepholeTailDup, or 0
    // when it does not qualify (or holds the jump at line from).
    Array* tdBlock(Array* lines, u32 li, String* L, u32 from)
        {
        Array* body = new Array();
        u32 n = (u32)0;
        for (u32 j = li + (u32)1; j < lines.count(); j = j + (u32)1)
            {
            String* u = ((String*)lines.get(j)).trimmed();
            if (isAsmMark(u))
                return (Array*)0;
            if (u.byteLength() == (u32)0 || u.hasPrefix(String.withCString("#")))
                continue;
            if (u.hasPrefix(String.withCString(".loc")))
                {
                body.add(lines.get(j));
                continue;
                }
            if (u.hasPrefix(String.withCString(".")) || u.byteAt(u.byteLength() - (u32)1) == (u8)':' || u.hasPrefix(String.withCString("ret")))
                return (Array*)0;
            n = n + (u32)1;
            if (n > (u32)6) // the reference's TAILDUP_MAX
                return (Array*)0;
            // An asm block's numeric label (`jmp 1b`) would resolve against
            // another label from the copy.
            if (u.hasPrefix(String.withCString("j")) || u.hasPrefix(String.withCString("loop")))
                {
                u32 sp = (u32)0;
                for (u32 q = (u32)1; q < u.byteLength() && sp == (u32)0; q = q + (u32)1)
                    if (u.byteAt(q) == (u8)'\t' || u.byteAt(q) == (u8)' ')
                        sp = q;
                if (sp != (u32)0)
                    {
                    String* op = u.substringFromByte(sp).trimmed();
                    if (op.byteLength() > (u32)0 && op.byteAt((u32)0) >= (u8)'0' && op.byteAt((u32)0) <= (u8)'9')
                        return (Array*)0;
                    }
                }
            body.add(lines.get(j));
            if (u.hasPrefix(String.withCString("jmp\t")))
                {
                if (u.substringFromByte((u32)4).trimmed().equals(L))
                    return (Array*)0;
                if (from > li && from <= j)
                    return (Array*)0;
                return body;
                }
            }
        return (Array*)0;
        }

    // reach[h]: the furthest line candidate h's checks read. A rewrite changes
    // line i or the line after it (r, the lowest index touched); a candidate
    // that never read as far as r fails again exactly as before, so the scan
    // resumes at the first one that did, instead of at the top (#331; the
    // reach[] of peepholeCopyProp, bug 621). Same rewrites, same order.
    Array* peepholeFallthroughLines(Array* lines)
        {
        u32 n0 = lines.count();
        u32* reach = new u32[n0 + (u32)1];
        u32 start = (u32)0;
        bool again = true;
        while (again)
            {
            again = false;
            u32 r = (u32)0;
            for (u32 i = start; i < lines.count() && !again; i = i + (u32)1)
                {
                reach[i] = i;
                String* t = ((String*)lines.get(i)).trimmed();
                String* tgt = ftJmpTarget(t);
                if (tgt != (String*)0)
                    {
                    i32 j = ftNextReal(lines, i);
                    reach[i] = j < (i32)0 ? lines.count() : (u32)j;
                    if (j < (i32)0)
                        continue;
                    String* lb = ftLabelOf((String*)lines.get((u32)j));
                    if (lb != (String*)0 && lb.equals(tgt))
                        {
                        lines.removeAt(i);
                        r = i;
                        again = true;
                        }
                    continue;
                    }
                if (t.byteLength() < (u32)3 || t.byteAt((u32)0) != (u8)'j')
                    continue;
                u32 sp = (u32)0;
                for (u32 q = (u32)1; q < t.byteLength() && sp == (u32)0; q = q + (u32)1)
                    if (t.byteAt(q) == (u8)'\t' || t.byteAt(q) == (u8)' ')
                        sp = q;
                if (sp == (u32)0)
                    continue;
                String* ic = ftInvert(t.substringBytes((u32)1, sp - (u32)1));
                if (ic == (String*)0)
                    continue;
                String* LT = t.substringFromByte(sp).trimmed();
                i32 j = ftNextReal(lines, i);
                reach[i] = j < (i32)0 ? lines.count() : (u32)j;
                if (j < (i32)0)
                    continue;
                String* LF = ftJmpTarget(((String*)lines.get((u32)j)).trimmed());
                if (LF == (String*)0)
                    continue;
                i32 k = ftNextReal(lines, (u32)j);
                reach[i] = k < (i32)0 ? lines.count() : (u32)k;
                if (k < (i32)0)
                    continue;
                String* nextLbl = ftLabelOf((String*)lines.get((u32)k));
                if (nextLbl == (String*)0)
                    continue;
                if (nextLbl.equals(LF))
                    {
                    lines.removeAt((u32)j);
                    r = (u32)j;
                    again = true;
                    continue;
                    }
                if (nextLbl.equals(LT))
                    {
                    String* nl = String.withCString("\tj");
                    nl.append(ic);
                    nl.appendCString("\t");
                    nl.append(LF);
                    lines.set(i, (Object*)nl);
                    lines.removeAt((u32)j);
                    r = i;
                    again = true;
                    }
                }
            if (again)
                {
                start = r;
                for (u32 h = (u32)0; h < r; h = h + (u32)1)
                    if (reach[h] >= r)
                        {
                        start = h;
                        h = r;
                        }
                }
            }
        delete reach;
        return lines;
        }

    // reach[k]: the furthest line candidate k's scans read, for the candidates
    // already tried in this pass. A rewrite at line i changes only line i (gone)
    // and its consumer (after i), so a candidate that never read as far as i
    // fails again exactly as before; the scan resumes at the first one that did,
    // instead of at the top. Same rewrites, in the same order (bug 621).
    Array* peepholeCopyPropLines(Array* lines)
        {
        if (_parseNone == (Array*)0)
            _parseNone = new Array();
        _parseMemo = new Map();
        Array* res = copyPropLinesNow(lines);
        _parseMemo = (Map*)0;
        return res;
        }

    Array* copyPropLinesNow(Array* lines)
        {
        Array* reach = new Array();
        u32 start = (u32)0;
        bool again = true;
        while (again)
            {
            again = false;
            for (u32 i = start; i + (u32)1 < lines.count() && !again; i = i + (u32)1)
                {
                while (reach.count() <= i)
                    reach.add((Object*)Number.withU32((u32)0));
                reach.set(i, (Object*)Number.withU32(i));
                _cpFar = i;
                String* mm = (String*)0;
                Array* mo = parseLine((String*)lines.get(i));
                mm = takeMnem(mo);
                if (mo == (Array*)0 || mo.count() != (u32)2)
                    continue;
                if (!mm.equals(String.withCString("mov")))
                    continue;
                String* D = (String*)mo.get((u32)0);
                String* S = (String*)mo.get((u32)1);
                if (D.equals(S))
                    continue;
                String* dcanon = canonOf(D);
                if (dcanon == (String*)0)
                    continue; // D is not a bare register
                if (!dcanon.equals(String.withCString("rax")) && !dcanon.equals(String.withCString("rcx")) && !dcanon.equals(String.withCString("rdx")))
                    continue; // D must be scratch
                String* scanon = canonOf(S);
                if (scanon == (String*)0)
                    continue; // S must be a bare register
                i32 cons = findConsumer(lines, i, D, dcanon, scanon);
                reach.set(i, (Object*)Number.withU32(_cpFar));
                if (cons < (i32)0)
                    continue;
                String* cm = (String*)0;
                Array* co = parseLine((String*)lines.get((u32)cons));
                cm = takeMnem(co);
                if (co == (Array*)0)
                    continue;
                if (isShift(cm) && dcanon.equals(String.withCString("rcx")))
                    continue;
                bool cWr0 = writesOp0(cm) && co.count() >= (u32)1 && canonOf((String*)co.get((u32)0)) != (String*)0;
                bool used = false;
                Array* no = new Array();
                for (u32 k = (u32)0; k < co.count(); k = k + (u32)1)
                    {
                    String* o = (String*)co.get(k);
                    if ((k > (u32)0 || !cWr0) && mentions(o, D))
                        {
                        no.add((Object*)substTok(o, D, S));
                        used = true;
                        }
                    else
                        {
                        no.add((Object*)o);
                        }
                    }
                if (!used)
                    continue;
                bool dead = deadAfter(lines, (u32)cons, D, dcanon, cm, co);
                reach.set(i, (Object*)Number.withU32(_cpFar));
                if (!dead)
                    continue;
                String* line = (String*)lines.get((u32)cons);
                String* rebuilt = line.substringBytes((u32)0, line.byteIndexOf(cm));
                rebuilt.append(cm);
                for (u32 k = (u32)0; k < no.count(); k = k + (u32)1)
                    {
                    rebuilt.appendCString(k == (u32)0 ? "\t" : ", ");
                    rebuilt.append((String*)no.get(k));
                    }
                lines.set((u32)cons, (Object*)rebuilt);
                lines.removeAt(i);
                u32 from = (u32)0;
                while (((Number*)reach.get(from)).asU32() < i)
                    from = from + (u32)1;
                while (reach.count() > from)
                    reach.removeAt(reach.count() - (u32)1);
                start = from;
                again = true;
                }
            }
        return lines;
        }

    // The first line that USES D as a source, through "transparent" lines only.
    // Adjacency is not required: the value is often computed between the move
    // and its store. The scan stops at a control transfer, an implicit clobber,
    // a write to S, a redefinition of D, or a block boundary.
    i32 findConsumer(Array* lines, u32 i, String* D, String* dcanon, String* scanon)
        {
        Array* dviews = viewsOf(dcanon);
        for (u32 j = i + (u32)1; j < lines.count(); j = j + (u32)1)
            {
            String* jm = (String*)0;
            if (j > _cpFar)
                _cpFar = j;
            Array* jo = parseLine((String*)lines.get(j));
            jm = takeMnem(jo);
            if (jo == (Array*)0)
                {
                if (((String*)lines.get(j)).trimmed().byteLength() == (u32)0)
                    continue;
                return (i32)-1; // a label or directive
                }
            if (isCtrl(jm) || implicitClobber(jm))
                return (i32)-1;
            bool wr0 = writesOp0(jm) && jo.count() >= (u32)1 && canonOf((String*)jo.get((u32)0)) != (String*)0;
            if (wr0)
                {
                String* w = canonOf((String*)jo.get((u32)0));
                if (w.equals(scanon))
                    return (i32)-1; // S clobbered
                }
            bool dInSrc = false;
            for (u32 k = wr0 ? (u32)1 : (u32)0; k < jo.count() && !dInSrc; k = k + (u32)1)
                if (mentionsAny((String*)jo.get(k), dviews))
                    dInSrc = true;
            if (dInSrc)
                {
                // D is an ACCUMULATOR here — also written — so the move is live.
                if (wr0 && canonOf((String*)jo.get((u32)0)).equals(dcanon))
                    return (i32)-1;
                return (i32)j;
                }
            if (wr0 && canonOf((String*)jo.get((u32)0)).equals(dcanon))
                return (i32)-1; // dead store
            }
        return (i32)-1;
        }

    // D's whole register family must be dead after the consumer. A read before
    // any kill means live; a pure redefinition, or reaching the end with no
    // read, means dead. This is what keeps the ARC null check safe:
    // `cmp p, #; jb .skip; add [p-2], 1` has a later `[rax-2]` read, so the
    // move into rax is kept.
    bool deadAfter(Array* lines, u32 cons, String* D, String* dcanon, String* cm, Array* co)
        {
        Array* dviews = viewsOf(dcanon);
        for (u32 j = cons + (u32)1; j < lines.count(); j = j + (u32)1)
            {
            String* jm = (String*)0;
            if (j > _cpFar)
                _cpFar = j;
            Array* jo = parseLine((String*)lines.get(j));
            jm = takeMnem(jo);
            if (jo == (Array*)0)
                {
                if (isAsmMark(((String*)lines.get(j)).trimmed()))
                    return false; // the asm may read it
                // The ARC forward stubs (#636) come after the function's last
                // block and are reached only by a jump: nothing past here reads
                // a value of the body. As the reference.
                if (((String*)lines.get(j)).trimmed().hasPrefix(String.withCString(".L_arcf_")))
                    return true;
                continue; // a label, directive or blank
                }
            if (implicitClobber(jm))
                return false; // a hidden use: assume live
            if (mentionsAny((String*)lines.get(j), dviews))
                {
                // A pure overwrite of exactly D, with D absent from the sources,
                // KILLS the old value before it is read.
                bool pureDef = writesOp0(jm) && jo.count() >= (u32)1 && ((String*)jo.get((u32)0)).equals(D);
                bool srcReads = false;
                if (pureDef)
                    for (u32 k = (u32)1; k < jo.count(); k = k + (u32)1)
                        if (mentionsAny((String*)jo.get(k), dviews))
                            srcReads = true;
                return pureDef && !srcReads;
                }
            }
        return true;
        }

    Array* viewsOf(String* canon)
        {
        buildRegTables();
        Object* o = _views.get((Hashable*)canon);
        return o == (Object*)0 ? new Array() : (Array*)o;
        }

    static bool mentionsAny(String* s, Array* toks)
        {
        for (u32 i = (u32)0; i < toks.count(); i = i + (u32)1)
            if (mentions(s, (String*)toks.get(i)))
                return true;
        return false;
        }

    // ── Address folding and compare fusion ───────────────────────────────
    //
    // A single-use ElementAddr/FieldAddr folds into its consumer's MEMORY
    // OPERAND, which on this machine is a real addressing mode. A load's
    // consumer has to be adjacent; a STORE's need not be, because the base and
    // index are recomputed at the store site.
    // A VLoad whose one reader is an integer V-binop at 32 or 64 bytes, later
    // in the block with nothing between that writes memory, is not made: the
    // binop reads the memory itself (`vpxord zmm, zmm, [mem]`), one op and
    // one register fewer (#42, array_sum), in a block with no VStore. VEX and
    // EVEX take an unaligned
    // memory operand; 16-byte SSE would need it aligned, and float binops may
    // fuse into an FMA, so neither folds; nor does vpmulld, which ran 1%
    // slower from memory in matrix_mul. The load goes in operand 1, or in
    // operand 0 of a commutative op, which emitVBin swaps. Decided before the
    // vector registers are given out. As the reference's computeVecLoadFolds.
    static bool vlFoldOp(u16 op)
        {
        return op == opVAdd || op == opVSub || op == opVAnd
            || op == opVOr || op == opVXor || op == opVMax
            || op == opVMin;
        }

    void computeVecLoadFolds(IRFunc* fn)
        {
        _vlFold = new Map();
        if (_hasAsm)
            return;
        Map* uc = new Map();
        Map* useOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            countIn(uc, useOf, bb.phis());
            countIn(uc, useOf, bb.insns());
            if (bb.term() != (IRInsn*)0)
                countOne(uc, useOf, bb.term());
            }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            Array* ins = ((IRBlock*)fn.blocks().get(b)).insns();
            Map* at = new Map();
            bool stores = false;
            for (u32 i = (u32)0; i < ins.count(); i = i + (u32)1)
                {
                at.set((Hashable*)ins.get(i), (Object*)Number.with(i));
                if (((IRInsn*)ins.get(i)).isOp(opVStore))
                    stores = true;
                }
            // A block that stores vectors keeps its loads: in a store-bound
            // loop (mem_copy, array_map, matrix_mul) the folded form ran 1-4%
            // slower on Zen 5, fewer instructions in more cycles.
            if (stores)
                continue;
            for (u32 i = (u32)0; i < ins.count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)ins.get(i);
                if (!vlFoldOp(n.opc()) || n.res() == (IRValue*)0 || n.ops().count() != 2)
                    continue;
                String* t = n.res().ty();
                if (!(isWideVecTy(t) || isWide512VecTy(t)) || CgCommon.isFloatTy(laneOf(t)))
                    continue;
                for (u32 kk = (u32)0; kk < (u32)2; kk = kk + (u32)1)
                    {
                    u32 k = (u32)1 - kk;
                    if (k == 0 && n.isOp(opVSub))
                        continue;
                    IROperand* o = (IROperand*)n.ops().get(k);
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0 || useCount(uc, o.val()) != (u32)1)
                        continue;
                    IRInsn* d = defInsnFor(o.val());
                    if (d == (IRInsn*)0 || !d.isOp(opVLoad) || d.res() == (IRValue*)0 || !d.res().ty().equals(t))
                        continue;
                    Object* di = at.get((Hashable*)d);
                    if (di == (Object*)0)
                        continue;
                    bool clean = true;
                    for (u32 j = ((Number*)di).asU32() + (u32)1; j < i && clean; j = j + (u32)1)
                        {
                        IRInsn* m = (IRInsn*)ins.get(j);
                        if (m.memRes() != (IRValue*)0 && !m.isOp(opLoad) && !m.isOp(opVLoad))
                            clean = false;
                        }
                    if (!clean)
                        continue;
                    _vlFold.set((Hashable*)o.val(), (Object*)d);
                    break;
                    }
                }
            }
        }

    void computeFoldsAndFusion(IRFunc* fn)
        {
        _fold = new Map();
        _zxIdx = new Map();
        Array* vk = _vlFold.allKeys();
        for (u32 i = (u32)0; i < vk.count(); i = i + (u32)1)
            _fold.set((Hashable*)vk.get(i), _vlFold.get((Hashable*)vk.get(i)));
        _fusedCmp = new Map();
        _selSkip = new Map();
        _selCmp = new Map();
        _selSink = new Map();
        _nonNeg = new Map();
        _fmaUc = new Map();
        // The avx2 and avx512 copies have FMA (the dispatcher requires it),
        // and fuse what the IR marks `contract`: :goal(speed) code and C built
        // with -ffp-contract=fast (owner, 2026-10-26). It was held off while
        // fused C perlin ran 33% slower on Zen 5; that was the cvtsi2ss false
        // dependency, fixed in 0.87.3, and fused it is now 12% faster (73.8
        // ms against 83.5). On by the owner, 2026-10-28.
        _fmaOk = fn.simdLevel() != (String*)0 || _buildFma;
        // A build that needs an FMA CPU is VEX throughout (FMA comes with
        // AVX), so every function may use the three-operand forms, not only
        // the copies of a dispatching build: perlin built -march=x86-64-v4
        // ran 3.7% slower than its own avx512 copy for want of them (#24).
        _vexOk = fn.simdLevel() != (String*)0 || _buildFma;
        _avx512Ok = (fn.simdLevel() != (String*)0 && fn.simdLevel().equals(String.withCString("avx512")))
                    || _buildAvx512;
        // The vectors whose lanes are all one value: VMulHi's odd-lane shuffle
        // of one is the same register, so it is not made (2026-11-01). As the
        // reference.
        _splatVec = new Map();
        _fZero = new Map();
        for (u32 sbi = (u32)0; sbi < fn.blocks().count(); sbi = sbi + (u32)1)
            {
            IRBlock* sb = (IRBlock*)fn.blocks().get(sbi);
            for (u32 sni = (u32)0; sni < sb.insns().count(); sni = sni + (u32)1)
                {
                IRInsn* sn = (IRInsn*)sb.insns().get(sni);
                if (sn.isOp(opVSplat) && sn.res() != (IRValue*)0)
                    _splatVec.set((Hashable*)Number.withU32(sn.res().pid()), (Object*)Number.withU32((u32)1));
                if (isPosZeroConst(sn))
                    _fZero.set((Hashable*)Number.withU32(sn.res().pid()), (Object*)Number.withU32((u32)1));
                }
            }
        if (_hasAsm)
            return;
        Map* uc = new Map();
        _fmaUc = uc;
        // A loop-carried addend fuses like any other under speed. It used to
        // stay separate (perlin's `sum = sum + n * amp` measured 94 -> 111 ms
        // fused, before the cvtsi2ss false dependency was fixed in 0.87.3),
        // but then an unrolled sum was one separate step and three fused
        // ones, neither chain (#838). Re-measured on Zen 5 with the whole
        // chain fused: perlin, the par set and matrix_mul_f32 all within
        // noise at -mavx2 and -mavx512 (2026-11-29). Do not bring the
        // exception back without measuring again. As the reference.
        Map* useOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            // Phi operands live in a SEPARATE list from the instructions, and a
            // value consumed only by a loop-carried phi — a pointer advance's
            // back edge — is still multiply-used and must NOT be folded away.
            countIn(uc, useOf, bb.phis());
            countIn(uc, useOf, bb.insns());
            if (bb.term() != (IRInsn*)0)
                countOne(uc, useOf, bb.term());
            }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            Array* ins = bb.insns();
            for (u32 i = (u32)0; i < ins.count(); i = i + (u32)1)
                {
                IRInsn* ea = (IRInsn*)ins.get(i);
                bool isEA = ea.isOp(opElementAddr);
                if (!isEA && !ea.isOp(opFieldAddr))
                    continue;
                if (ea.res() == (IRValue*)0)
                    continue;
                if (useCount(uc, ea.res()) != (u32)1)
                    continue;
                if (isEA)
                    {
                    // Only a power-of-two stride is an x86 scale factor.
                    IROperand* bop = (IROperand*)ea.ops().get((u32)0);
                    u32 st = (u32)1;
                    if (bop.kind() == (u8)OPK_USE && bop.val() != (IRValue*)0)
                        {
                        String* pte = pointeeOf(bop.val().ty());
                        if (pte != (String*)0)
                            st = fieldWidth(pte);
                        }
                    if (st != (u32)1 && st != (u32)2 && st != (u32)4 && st != (u32)8)
                        continue;
                    }
                Object* cu = useOf.get((Hashable*)ea.res());
                if (cu == (Object*)0)
                    continue;
                IRInsn* cons = (IRInsn*)cu;
                if (cons.ops().count() < (u32)1)
                    continue;
                IROperand* p0 = (IROperand*)cons.ops().get((u32)0);
                if (p0.kind() != (u8)OPK_USE || p0.val() != ea.res())
                    continue;
                // (a) A load IN THE SAME BLOCK folds into its source operand;
                // a vector load the same. It had to be the next instruction,
                // which left the first of an unrolled copy's two loads unfolded.
                if ((cons.isOp(opLoad) || cons.isOp(opVLoad)) && blockHasInsn(ins, cons) && !(cons.res() != (IRValue*)0 && isAggTy(cons.res().ty())))
                    {
                    _fold.set((Hashable*)ea.res(), (Object*)ea);
                    continue;
                    }
                // A vector store likewise; its value is never an aggregate.
                if (cons.isOp(opVStore) && cons.ops().count() >= 2)
                    {
                    _fold.set((Hashable*)ea.res(), (Object*)ea);
                    continue;
                    }
                // (b) A store whose ADDRESS is this value folds into its
                // destination operand, adjacent or not. An aggregate store keeps
                // the byte-copy path.
                if (cons.isOp(opStore) && cons.ops().count() >= 2)
                    {
                    IROperand* vv = (IROperand*)cons.ops().get((u32)1);
                    String* vt = vv.kind() == (u8)OPK_USE && vv.val() != (IRValue*)0
                                     ? vv.val().ty()
                                     : (String*)0;
                    if (isAggTy(vt))
                        continue;
                    _fold.set((Hashable*)ea.res(), (Object*)ea);
                    }
                }
            }
        // (d) A 32-bit value zero-extended only to index one folded address
        // (clang's `zext i32 to i64` before a getelementptr) is not extended
        // at all: the folded address reads the source's home as 64 bits,
        // whose upper half the 32-bit write that made it has already cleared,
        // as a homed unsigned 32-bit index is read (foldedMemOp). The copy
        // into a second register was most of perlin.cpp's remaining time
        // against perlin.c (#705).
        Array* fks = _fold.allKeys();
        for (u32 i = (u32)0; i < fks.count(); i = i + (u32)1)
            {
            IRInsn* ea = (IRInsn*)_fold.get((Hashable*)fks.get(i));
            if (!ea.isOp(opElementAddr) || ea.ops().count() < (u32)2)
                continue;
            IROperand* iop = (IROperand*)ea.ops().get((u32)1);
            if (iop.kind() != (u8)OPK_USE || iop.val() == (IRValue*)0 || useCount(uc, iop.val()) != (u32)1)
                continue;
            IRInsn* zx = defInsnFor(iop.val());
            if (zx == (IRInsn*)0 || !zx.isOp(opZExt) || zx.ops().count() < (u32)1)
                continue;
            IROperand* src = (IROperand*)zx.ops().get((u32)0);
            if (src.kind() != (u8)OPK_USE || src.val() == (IRValue*)0)
                continue;
            String* st = src.val().ty();
            if (fieldWidth(st) != (u32)4 || CgCommon.isFloatTy(st) || isVecTy(st) || fieldWidth(iop.val().ty()) != (u32)8)
                continue;
            _zxIdx.set((Hashable*)iop.val(), (Object*)zx);
            }
        // (c) A scalar Load whose only use is a 256- or 512-bit VSplat later
        // in the block, with nothing that writes memory between them, is
        // elided: the splat reads memory itself. Mirrors the original.
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            Array* ins = ((IRBlock*)fn.blocks().get(b)).insns();
            for (u32 i = (u32)0; i < ins.count(); i = i + (u32)1)
                {
                IRInsn* ld = (IRInsn*)ins.get(i);
                if (!ld.isOp(opLoad) || ld.res() == (IRValue*)0 || ld.ops().count() < 1)
                    continue;
                if (((IROperand*)ld.ops().get((u32)0)).kind() != (u8)OPK_USE)
                    continue;
                if (useCount(uc, ld.res()) != (u32)1)
                    continue;
                Object* su = useOf.get((Hashable*)ld.res());
                if (su == (Object*)0)
                    continue;
                IRInsn* sp = (IRInsn*)su;
                if (!sp.isOp(opVSplat) || sp.res() == (IRValue*)0 || !(isWideVecTy(sp.res().ty()) || isWide512VecTy(sp.res().ty())))
                    continue;
                u32 lw = fieldWidth(ld.res().ty());
                if (!(lw == (u32)4 || lw == (u32)8) || isAggTy(ld.res().ty()))
                    continue;
                u32 j = i + (u32)1;
                bool clean = true;
                while (j < ins.count() && (IRInsn*)ins.get(j) != sp)
                    {
                    IRInsn* m = (IRInsn*)ins.get(j);
                    if (m.memRes() != (IRValue*)0 && !m.isOp(opLoad) && !m.isOp(opVLoad))
                        clean = false;
                    j = j + (u32)1;
                    }
                if (!clean || j >= ins.count())
                    continue;
                _fold.set((Hashable*)ld.res(), (Object*)ld);
                }
            }
        // A block ending in a CondBranch whose condition is an ICmp that is the
        // block's LAST instruction — so the flags reach the branch untouched —
        // and is read only by that branch.
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            IRInsn* term = bb.term();
            if (term == (IRInsn*)0 || !term.isOp(opCondBranch))
                continue;
            IROperand* cond = (IROperand*)0;
            for (u32 k = (u32)0; k < term.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)term.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK)
                    {
                    cond = o;
                    break;
                    }
                }
            if (cond == (IROperand*)0 || cond.kind() != (u8)OPK_USE)
                continue;
            if (cond.val() == (IRValue*)0 || useCount(uc, cond.val()) != (u32)1)
                continue;
            if (bb.insns().count() == (u32)0)
                continue;
            IRInsn* last = (IRInsn*)bb.insns().get(bb.insns().count() - (u32)1);
            if (!last.isOp(opICmp))
                continue;
            if (last.res() != cond.val())
                continue;
            _fusedCmp.set((Hashable*)cond.val(), (Object*)last);
            }
        // Compare-and-select fusion: an ICmp whose ONLY uses are Select
        // conditions in the same block. Without it the condition is
        // materialised (setcc/movzx) and then tested AGAIN before the cmov —
        // four instructions to re-derive flags the cmp already set. Fused, the
        // ICmp emits nothing and the compare is re-issued at each Select, whose
        // cmov or branch reads the flags directly (perlin's grad() picks two
        // values on one `g < 4`). Immediate right-hand side only: the re-issue
        // then needs one scratch register, and rax/rdx are taken.
        for (u32 b2 = (u32)0; b2 < fn.blocks().count(); b2 = b2 + (u32)1)
            {
            IRBlock* bb2 = (IRBlock*)fn.blocks().get(b2);
            Map* defs = new Map();
            Map* selUses = new Map();
            for (u32 i2 = (u32)0; i2 < bb2.insns().count(); i2 = i2 + (u32)1)
                {
                IRInsn* in2 = (IRInsn*)bb2.insns().get(i2);
                if (in2.res() != (IRValue*)0)
                    defs.set((Hashable*)in2.res(), (Object*)in2);
                if (in2.isOp(opSelect) && in2.ops().count() >= 3)
                    {
                    IROperand* sc = (IROperand*)in2.ops().get((u32)0);
                    if (sc.kind() == (u8)OPK_USE && sc.val() != (IRValue*)0)
                        {
                        Object* was = selUses.get((Hashable*)sc.val());
                        u32 nu = was == (Object*)0 ? (u32)1 : ((Number*)was).asU32() + (u32)1;
                        selUses.set((Hashable*)sc.val(), (Object*)Number.withU32(nu));
                        }
                    }
                }
            for (u32 i2 = (u32)0; i2 < bb2.insns().count(); i2 = i2 + (u32)1)
                {
                IRInsn* in2 = (IRInsn*)bb2.insns().get(i2);
                if (!in2.isOp(opSelect))
                    continue;
                if (in2.res() == (IRValue*)0 || in2.ops().count() < (u32)3)
                    continue;
                IROperand* c2 = (IROperand*)in2.ops().get((u32)0);
                if (c2.kind() != (u8)OPK_USE || c2.val() == (IRValue*)0)
                    continue;
                Object* su = selUses.get((Hashable*)c2.val());
                if (su == (Object*)0 || useCount(uc, c2.val()) != ((Number*)su).asU32())
                    continue;
                IRInsn* cmp2 = (IRInsn*)defs.get((Hashable*)c2.val());
                if (cmp2 == (IRInsn*)0 || !cmp2.isOp(opICmp))
                    continue;
                if (cmp2.ops().count() < (u32)2)
                    continue;
                if (_fusedCmp.get((Hashable*)c2.val()) != (Object*)0)
                    continue;
                IROperand* r2 = (IROperand*)cmp2.ops().get((u32)1);
                if (r2.kind() != (u8)OPK_IMMI)
                    continue;
                i64 k2 = r2.imm();
                if (k2 < (i64)-2147483648 || k2 > (i64)2147483647)
                    continue;
                // `(x & m) == 0` / `!= 0` with the And used only here: the
                // Select tests x against m itself (`test r11d, 4`), and the And
                // is not emitted. The stand-in And-with-predicate is what the
                // Select reads, and its operands (x) are what the allocator
                // keeps live to each Select.
                IRInsn* use2 = (IRInsn*)_selSkip.get((Hashable*)c2.val());
                if (use2 == (IRInsn*)0)
                    {
                    use2 = cmp2;
                    IROperand* l2 = (IROperand*)cmp2.ops().get((u32)0);
                    IRInsn* d2 = l2.kind() == (u8)OPK_USE && l2.val() != (IRValue*)0
                                     ? (IRInsn*)defs.get((Hashable*)l2.val()) : (IRInsn*)0;
                    String* p2 = cmp2.pred();
                    bool eqne = p2 != (String*)0
                                && (p2.equals(String.withCString("EQ")) || p2.equals(String.withCString("NE")));
                    if (k2 == 0 && eqne && d2 != (IRInsn*)0 && d2.isOp(opAnd)
                        && d2.res() != (IRValue*)0 && d2.ops().count() == (u32)2
                        && ((IROperand*)d2.ops().get((u32)0)).kind() == (u8)OPK_USE
                        && ((IROperand*)d2.ops().get((u32)0)).val() != (IRValue*)0
                        && ((IROperand*)d2.ops().get((u32)1)).kind() == (u8)OPK_IMMI
                        && useCount(uc, d2.res()) == (u32)1)
                        {
                        IRValue* xv2 = ((IROperand*)d2.ops().get((u32)0)).val();
                        u32 xw2 = widthOfValue(xv2);
                        i64 m2 = ((IROperand*)d2.ops().get((u32)1)).imm();
                        if (!CgCommon.isFloatTy(xv2.ty()) && !xv2.ty().hasPrefix(String.withCString("Vec"))
                            && xw2 >= (u32)1 && xw2 <= (u32)8 && m2 > (i64)0 && m2 <= (i64)2147483647
                            && (xw2 >= (u32)4 || m2 < ((i64)1 << (i64)((u32)8 * xw2))))
                            {
                            use2 = IRInsn.with(String.withCString("And"));
                            use2.copyDbg(cmp2);
                            use2.setPred(p2);
                            use2.add((IROperand*)d2.ops().get((u32)0));
                            use2.add((IROperand*)d2.ops().get((u32)1));
                            _selSkip.set((Hashable*)d2.res(), (Object*)d2);
                            }
                        }
                    }
                _selSkip.set((Hashable*)c2.val(), (Object*)use2);
                _selCmp.set((Hashable*)in2.res(), (Object*)use2);
                }
            // Non-negative signed 32-bit values (see _nonNeg).
            for (u32 i2 = (u32)0; i2 < bb2.insns().count(); i2 = i2 + (u32)1)
                {
                IRInsn* in2 = (IRInsn*)bb2.insns().get(i2);
                bool isAnd = in2.isOp(opAnd);
                if ((!isAnd && !in2.isOp(opAdd)) || in2.res() == (IRValue*)0
                    || in2.ops().count() != (u32)2 || fieldWidth(in2.res().ty()) != (u32)4)
                    continue;
                i64 most = (i64)-1;
                for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1)
                    {
                    IROperand* mo = (IROperand*)in2.ops().get(q);
                    IROperand* other = (IROperand*)in2.ops().get((u32)1 - q);
                    if (mo.kind() != (u8)OPK_IMMI || mo.imm() < (i64)0 || mo.imm() > (i64)2147483647)
                        continue;
                    if (isAnd)
                        most = mo.imm();
                    else if (other.kind() == (u8)OPK_USE && other.val() != (IRValue*)0
                             && _nonNeg.get((Hashable*)other.val()) != (Object*)0)
                        {
                        i64 m = ((Number*)_nonNeg.get((Hashable*)other.val())).asI64() + mo.imm();
                        if (m <= (i64)2147483647)
                            most = m;
                        }
                    break;
                    }
                if (most >= (i64)0)
                    _nonNeg.set((Hashable*)in2.res(), (Object*)Number.with(most));
                }
            // A float Select's true value computed after its branch (see
            // _selSink).
            // Not in a `:constantTime` function, whose float selects are
            // branchless (#1040, rule 1).
            for (u32 i2 = (u32)0; i2 < bb2.insns().count() && !fn.constantTime(); i2 = i2 + (u32)1)
                {
                IRInsn* in2 = (IRInsn*)bb2.insns().get(i2);
                if (!in2.isOp(opSelect) || in2.res() == (IRValue*)0
                    || in2.ops().count() < (u32)3 || !CgCommon.isFloatTy(in2.res().ty()))
                    continue;
                IROperand* t2 = (IROperand*)in2.ops().get((u32)1);
                if (t2.kind() != (u8)OPK_USE || t2.val() == (IRValue*)0 || useCount(uc, t2.val()) != (u32)1)
                    continue;
                IRInsn* d2 = (IRInsn*)defs.get((Hashable*)t2.val());
                if (d2 == (IRInsn*)0 || d2.res() == (IRValue*)0 || d2.ops().count() != (u32)2)
                    continue;
                u16 dop = d2.opc();
                if (dop != opFAdd && dop != opFSub
                    && dop != opFMul && dop != opFDiv)
                    continue;
                if (!d2.res().ty().equals(in2.res().ty()) || _selSkip.get((Hashable*)t2.val()) != (Object*)0
                    || _fold.get((Hashable*)t2.val()) != (Object*)0)
                    continue;
                _selSkip.set((Hashable*)t2.val(), (Object*)d2);
                _selSink.set((Hashable*)in2.res(), (Object*)d2);
                }
            }
        }

    static void countIn(Map* uc, Map* useOf, Array* list)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            countOne(uc, useOf, (IRInsn*)list.get(i));
        }

    static void countOne(Map* uc, Map* useOf, IRInsn* n)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                continue;
            Object* c = uc.get((Hashable*)o.val());
            uc.set((Hashable*)o.val(),
                   (Object*)Number.withU32((c == (Object*)0 ? (u32)0 : ((Number*)c).asU32()) + (u32)1));
            // Only meaningful while the count stays at one.
            useOf.set((Hashable*)o.val(), (Object*)n);
            }
        }

    static u32 useCount(Map* uc, IRValue* v)
        {
        Object* c = uc.get((Hashable*)v);
        return c == (Object*)0 ? (u32)0 : ((Number*)c).asU32();
        }

    // ── Calls ────────────────────────────────────────────────────────────
    //
    // Direct: [callee(Sym), arg0, …, mem]. Indirect: operand 0 is a
    // function-pointer use. Banked and cloaked are 6502 concepts and are plain
    // calls on a native target.
    void emitCall(IRFunc* fn, IRInsn* n, bool indirect)
        {
        if (n.ops().count() < (u32)1)
            return;
        IROperand* c0 = (IROperand*)n.ops().get((u32)0);
        if (!indirect && c0.kind() != (u8)OPK_SYM)
            return;
        u32 argEnd = n.ops().count();
        if (argEnd > (u32)1)
            {
            IROperand* last = (IROperand*)n.ops().get(argEnd - (u32)1);
            if (last.kind() == (u8)OPK_USE && last.val() != (IRValue*)0 && isMemTy(last.val().ty()))
                argEnd = argEnd - (u32)1; // drop the mem token
            }
        if (_win64)
            emitWin64Call(fn, n, indirect, argEnd);
        else
            emitSysVCall(fn, n, indirect, argEnd);
        }

    // Win64: the caller reserves a 32-byte shadow store, room for the stack
    // arguments (positions 4 and up), and a copy area for any >8-byte struct,
    // which is passed BY REFERENCE. A single POSITIONAL counter spans integers
    // and floats — each argument, scalar or struct, takes exactly one slot.
    void emitWin64Call(IRFunc* fn, IRInsn* n, bool indirect, u32 argEnd)
        {
        IROperand* wc = (IROperand*)n.ops().get((u32)0);
        if (!indirect && wc.kind() == (u8)OPK_SYM && CgCommon.anyByval(symNamed(wc.name()), argEnd))
            {
            unsupported(String.withCString("a C byval argument (System V only)"));
            return;
            }
        bool bigRet = n.res() != (IRValue*)0 && returnsBigAgg(n.res().ty());
        u32 cpos = bigRet ? (u32)1 : (u32)0;
        u32 wstack = (u32)0;
        u32 copyBytes = (u32)0;
        for (u32 i = (u32)1; i < argEnd; i = i + (u32)1)
            {
            String* t = argTypeOf(n, i);
            if (isAggTy(t) && aggSize(layoutOf(t)) > (u32)8)
                copyBytes = copyBytes + ((aggSize(layoutOf(t)) + (u32)15) & ~(u32)15);
            if (cpos >= (u32)4)
                wstack = wstack + (u32)1;
            cpos = cpos + (u32)1;
            }
        u32 copyBase = (u32)32 + wstack * (u32)8;
        u32 resv = ((copyBase + copyBytes) + (u32)15) & ~(u32)15;
        rspReserve(resv);

        Array* ir4 = win64ArgRegs();
        Array* ir4d = win64ArgRegs32();
        u32 pos = bigRet ? (u32)1 : (u32)0;
        u32 sstack = (u32)0;
        u32 copyOff = copyBase;
        for (u32 i = (u32)1; i < argEnd; i = i + (u32)1)
            {
            IROperand* a = (IROperand*)n.ops().get(i);
            String* t = argTypeOf(n, i);
            if (isAggTy(t) && aggSize(layoutOf(t)) > (u32)8)
                {
                u32 sz = aggSize(layoutOf(t));
                if (hasSlot(a.val()))
                    copyQwords(sz, slotOf(a.val()), copyOff);
                if (pos < (u32)4)
                    {
                    _out.appendFormat("\tlea\t%s, [rsp+%lu]\n",
                                      ((String*)ir4.get(pos)).cString(), copyOff);
                    }
                else
                    {
                    _out.appendFormat("\tlea\trax, [rsp+%lu]\n", copyOff);
                    _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)32 + (u32)8 * sstack);
                    sstack = sstack + (u32)1;
                    }
                copyOff = copyOff + ((sz + (u32)15) & ~(u32)15);
                pos = pos + (u32)1;
                continue;
                }
            // <=8 bytes: by value
            if (isAggTy(t))
                {
                if (pos < (u32)4)
                    {
                    if (hasSlot(a.val()))
                        _out.appendFormat("\tmov\t%s, [rbp-%lu]\n",
                                          ((String*)ir4.get(pos)).cString(), slotOf(a.val()));
                    }
                else if (hasSlot(a.val()))
                    {
                    _out.appendFormat("\tmov\trax, [rbp-%lu]\n", slotOf(a.val()));
                    _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)32 + (u32)8 * sstack);
                    sstack = sstack + (u32)1;
                    }
                pos = pos + (u32)1;
                continue;
                }
            if (CgCommon.isFloatTy(t))
                {
                if (pos < (u32)4)
                    {
                    String* x = String.withCString("xmm");
                    x.appendFormat("%lu", pos);
                    loadF(a, x);
                    // The Win64 ABI wants a floating argument to a VARIADIC
                    // callee in the matching integer register too, which is
                    // where msvcrt's printf reads it (bug 600: doubles printed
                    // 0.0). Slots are positional, so that register is free and
                    // a fixed-argument callee ignores it: always copying needs
                    // no knowledge of the callee.
                    _out.appendFormat("\tmovq\t%s, xmm%lu\n",
                                      ((String*)win64ArgRegs().get(pos)).cString(), pos);
                    }
                else
                    {
                    loadZX(a, (u8)'a');
                    _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)32 + (u32)8 * sstack);
                    sstack = sstack + (u32)1;
                    }
                pos = pos + (u32)1;
                continue;
                }
            if (pos < (u32)4)
                {
                readArgOp(a, (String*)ir4.get(pos), (String*)ir4d.get(pos));
                }
            else
                {
                loadZX(a, (u8)'a');
                _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)32 + (u32)8 * sstack);
                sstack = sstack + (u32)1;
                }
            pos = pos + (u32)1;
            }
        if (indirect)
            {
            loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
            _out.appendCString("\tmov\tr11, rax\n");
            }
        if (bigRet && hasSlot(n.res())) // the hidden result pointer
            _out.appendFormat("\tlea\trcx, [rbp-%lu]\n", slotOf(n.res()));
        if (indirect)
            _out.appendCString("\tcall\tr11\n");
        else
            _out.appendFormat("\tcall\t%s\n", safeSym(((IROperand*)n.ops().get((u32)0)).name()).cString());
        rspRelease(resv);
        if (bigRet)
            return; // already written through the sret
        captureResult(n);
        }

    // Copy an aggregate from a frame slot into the outgoing copy area, a
    // quadword at a time. r10 is the scratch — never an argument register.
    void copyQwords(u32 sz, u32 fromSlot, u32 toOff)
        {
        u32 q = (sz + (u32)7) / (u32)8;
        for (u32 k = (u32)0; k < q; k = k + (u32)1)
            {
            // Through rax, as the reference does (bug 142: r10 here was the one
            // divergence between the two win64 back ends — every fixture at
            // -O0, since the library's struct copies are kept there).
            _out.appendFormat("\tmov\trax, [rbp-%lu]\n", fromSlot - (u32)8 * k);
            _out.appendFormat("\tmov\t[rsp+%lu], rax\n", toOff + (u32)8 * k);
            }
        }

    // The SysV argument passing every call path shares (#336): ops and their
    // types (an empty string where an operand has none). A by-value aggregate
    // takes ceil(size/8) consecutive GP registers or goes whole on the stack
    // (#301); a float takes the next xmm or, past xmm7, the next stack slot
    // (#313); anything else the next GP register or stack slot. The three
    // call paths (plain, vtable, protocol) carried this twice each.
    static Array* sysvArgTys(Array* args)
        {
        Array* tys = new Array();
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            {
            IROperand* a = (IROperand*)args.get(i);
            String* t = a.kind() == (u8)OPK_USE && a.val() != (IRValue*)0 ? a.val().ty() : (String*)0;
            tys.add((Object*)(t == (String*)0 ? String.withCString("") : t));
            }
        return tys;
        }

    // A C argument's `byval` mark (the C/C++ reader's, on the callee's or
    // the function's own symbol): 0 for none, else the copy's stack
    // alignment, 8 or 16. Such a struct goes whole on the stack, in
    // argument order, whatever registers are left (System V's MEMORY class
    // for a struct passed by value), at an offset of its alignment.
    static u32 byvalAlignOf(IRSymbol* s, u32 i)
        {
        if (s == (IRSymbol*)0)
            return (u32)0;
        if (s.attr(String.withFormat("byval16_%u", i)))
            return (u32)16;
        if (s.attr(String.withFormat("byval_%u", i)))
            return (u32)8;
        return (u32)0;
        }

    // Each of n arguments' byval alignment (byvalAlignOf), or 0 when none
    // has one: xc's own calls, which never do.
    static Array* byvalMarks(IRSymbol* s, u32 n)
        {
        if (s == (IRSymbol*)0)
            return (Array*)0;
        Array* out = new Array();
        bool any = false;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            u32 a = X86_64.byvalAlignOf(s, i);
            any = any || a != (u32)0;
            out.add((Object*)Number.withU32(a));
            }
        return any ? out : (Array*)0;
        }

    static u32 byvalAt(Array* byv, u32 i)
        {
        if (byv == (Array*)0 || i >= byv.count())
            return (u32)0;
        return ((Number*)byv.get(i)).asU32();
        }

    // The outgoing stack words the arguments need.
    u32 sysvStackWords(Array* tys, bool memRet, Array* byv)
        {
        u32 cIreg = memRet ? (u32)1 : (u32)0;
        u32 cFreg = (u32)0;
        u32 nstack = (u32)0;
        for (u32 i = (u32)0; i < tys.count(); i = i + (u32)1)
            {
            String* t = (String*)tys.get(i);
            u32 bv = X86_64.byvalAt(byv, i);
            if (bv != (u32)0 && isAggTy(t))
                {
                if (bv == (u32)16 && (nstack & (u32)1) != (u32)0)
                    nstack = nstack + (u32)1;
                nstack = nstack + (aggSize(layoutOf(t)) + (u32)7) / (u32)8;
                }
            else if (isAggTy(t))
                {
                u32 nr = (aggSize(layoutOf(t)) + (u32)7) / (u32)8;
                if (cIreg + nr <= (u32)6)
                    cIreg = cIreg + nr;
                else
                    nstack = nstack + nr; // whole, on the stack (#301)
                }
            else if (CgCommon.isFloatTy(t))
                {
                // A float past xmm7 takes the next stack slot, as an integer
                // past r9 does (#313).
                if (cFreg < (u32)8)
                    cFreg = cFreg + (u32)1;
                else
                    nstack = nstack + (u32)1;
                }
            else if (cIreg < (u32)6)
                {
                cIreg = cIreg + (u32)1;
                }
            else
                {
                nstack = nstack + (u32)1;
                }
            }
        return nstack;
        }

    // Loads the arguments into their registers and stack slots (the area
    // already reserved); answers the number of xmm registers used, for al.
    u32 sysvMarshal(Array* ops, Array* tys, bool memRet, Array* ir64, Array* ir32, Array* byv)
        {
        u32 ireg = memRet ? (u32)1 : (u32)0;
        u32 freg = (u32)0;
        u32 sidx = (u32)0;
        for (u32 i = (u32)0; i < ops.count(); i = i + (u32)1)
            {
            IROperand* a = (IROperand*)ops.get(i);
            String* t = (String*)tys.get(i);
            u32 bv = X86_64.byvalAt(byv, i);
            if (bv != (u32)0 && isAggTy(t))
                {
                // A C struct by value (byval): whole on the stack, its words
                // in order, at an offset of its alignment; no register.
                if (bv == (u32)16 && (sidx & (u32)1) != (u32)0)
                    sidx = sidx + (u32)1;
                u32 nw = (aggSize(layoutOf(t)) + (u32)7) / (u32)8;
                for (u32 k = (u32)0; k < nw; k = k + (u32)1)
                    {
                    if (hasSlot(a.val()))
                        {
                        _out.appendFormat("\tmov\trax, [rbp-%lu]\n", slotOf(a.val()) - (u32)8 * k);
                        _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)8 * sidx);
                        }
                    sidx = sidx + (u32)1;
                    }
                }
            else if (isAggTy(t))
                {
                // The private xtc convention, shared with arm64: a by-value
                // struct occupies ceil(size/8) consecutive GP argument
                // registers, one per 8-byte chunk, and the callee spills them
                // back. Slots are padded to a multiple of 8, so the tail
                // chunk's over-read stays inside the slot.
                u32 nregs = (aggSize(layoutOf(t)) + (u32)7) / (u32)8;
                if (ireg + nregs <= (u32)6)
                    {
                    for (u32 k = (u32)0; k < nregs; k = k + (u32)1)
                        {
                        if (hasSlot(a.val()))
                            _out.appendFormat("\tmov\t%s, [rbp-%lu]\n",
                                              ((String*)ir64.get(ireg)).cString(),
                                              slotOf(a.val()) - (u32)8 * k);
                        ireg = ireg + (u32)1;
                        }
                    }
                else
                    {
                    // Past the registers it goes WHOLE on the stack, its words
                    // in order at the next outgoing slots, and the registers
                    // left stay for later arguments, as SysV passes it (#301).
                    // rax is free here, as for a scalar stack argument.
                    for (u32 k = (u32)0; k < nregs; k = k + (u32)1)
                        {
                        if (hasSlot(a.val()))
                            {
                            _out.appendFormat("\tmov\trax, [rbp-%lu]\n", slotOf(a.val()) - (u32)8 * k);
                            _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)8 * sidx);
                            }
                        sidx = sidx + (u32)1;
                        }
                    }
                }
            else if (CgCommon.isFloatTy(t))
                {
                if (freg < (u32)8)
                    {
                    String* x = String.withCString("xmm");
                    x.appendFormat("%lu", freg);
                    loadF(a, x);
                    freg = freg + (u32)1;
                    }
                else
                    {
                    // Past xmm7 its bits go through rax, which is not an
                    // argument register, to the next outgoing stack slot in
                    // source order (#313).
                    loadZX(a, (u8)'a');
                    _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)8 * sidx);
                    sidx = sidx + (u32)1;
                    }
                }
            else if (ireg < (u32)6)
                {
                readArgOp(a, (String*)ir64.get(ireg), (String*)ir32.get(ireg));
                ireg = ireg + (u32)1;
                }
            else
                {
                // Materialised zero-extended through rax into the reserved
                // area, in source order. rax is free here — it is reloaded
                // below as the vector-argument count.
                loadZX(a, (u8)'a');
                _out.appendFormat("\tmov\t[rsp+%lu], rax\n", (u32)8 * sidx);
                sidx = sidx + (u32)1;
                }
            }
        return freg;
        }

    void emitSysVCall(IRFunc* fn, IRInsn* n, bool indirect, u32 argEnd)
        {
        // A pre-pass sizes the outgoing area so ONE `sub rsp` reserves it, kept
        // 16-aligned: integer stack arguments, and a struct past the integer
        // registers, which goes whole on the stack (#301).
        // A >16-byte aggregate RESULT is MEMORY class: rdi carries a hidden
        // pointer to the result slot, shifting the GP arguments right by one.
        bool memRet = n.res() != (IRValue*)0 && returnsSysVMemAgg(n.res().ty());
        Array* sOps = new Array();
        Array* sTys = new Array();
        for (u32 i = (u32)1; i < argEnd; i = i + (u32)1)
            {
            sOps.add(n.ops().get(i));
            String* at = argTypeOf(n, i);
            sTys.add((Object*)(at == (String*)0 ? String.withCString("") : at));
            }
        // A direct call's C byval arguments (the callee symbol's marks).
        IROperand* callee = (IROperand*)n.ops().get((u32)0);
        Array* byv = !indirect && callee.kind() == (u8)OPK_SYM
            ? X86_64.byvalMarks(symNamed(callee.name()), sOps.count()) : (Array*)0;
        u32 nstack = sysvStackWords(sTys, memRet, byv);
        u32 resv = ((nstack * (u32)8) + (u32)15) & ~(u32)15;
        if (resv != (u32)0)
            rspReserve(resv);

        Array* ir64 = sysvArgRegs();
        Array* ir32 = sysvArgRegs32();
        u32 freg = sysvMarshal(sOps, sTys, memRet, ir64, ir32, byv);
        if (indirect)
            {
            loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
            _out.appendCString("\tmov\tr11, rax\n");
            }
        if (memRet && hasSlot(n.res())) // hidden sret → rdi = &result slot
            _out.appendFormat("\tlea\trdi, [rbp-%lu]\n", slotOf(n.res()));
        // al carries the number of vector arguments, which the variadic ABI
        // requires of every call, variadic or not.
        _out.appendFormat("\tmov\teax, %lu\n", freg);
        if (indirect)
            _out.appendCString("\tcall\tr11\n");
        else
            _out.appendFormat("\tcall\t%s\n", safeSym(((IROperand*)n.ops().get((u32)0)).name()).cString());
        if (resv != (u32)0)
            rspRelease(resv);
        if (memRet)
            return; // result already written through sret into its slot
        captureResult(n);
        }

    String* argTypeOf(IRInsn* n, u32 i)
        {
        IROperand* a = (IROperand*)n.ops().get(i);
        if (a.kind() != (u8)OPK_USE || a.val() == (IRValue*)0)
            return (String*)0;
        return a.val().ty();
        }

    void captureResult(IRInsn* n)
        {
        IRValue* res = n.res();
        if (res == (IRValue*)0 || isMemTy(res.ty()))
            return;
        if (isAggTy(res.ty()))
            {
            aggFromRetRegs(res);
            return;
            }
        if (CgCommon.isFloatTy(res.ty()))
            {
            storeF(String.withCString("xmm0"), res);
            return;
            }
        store((u8)'a', res);
        }

    // A call argument into a named argument register, width- and home-aware.
    void readArgOp(IROperand* a, String* r64, String* r32)
        {
        if (a.kind() == (u8)OPK_IMMI)
            {
            _out.appendFormat("\tmov\t%s, %s\n", r64.cString(), immText(a).cString());
            return;
            }
        if (a.kind() != (u8)OPK_USE || a.val() == (IRValue*)0)
            {
            _out.appendFormat("\txor\t%s, %s\n", r64.cString(), r64.cString());
            return;
            }
        IRValue* v = a.val();
        u32 w = widthOfValue(v);
        String* home = homeOf(v);
        // A signed byte or halfword goes sign-extended to 32 bits: clang and
        // gcc mark such a parameter `signext` and read the whole register, so
        // a C function left to clang took a zero-extended -1 as 65535. An
        // unsigned one goes zero-extended, as `zeroext` asks. xc's own callees
        // read the parameter at its width either way. As the reference.
        u8* ext = isSignedTy(v.ty()) ? "movsx" : "movzx";
        if (home != (String*)0)
            {
            if (w >= (u32)8)
                movFromHome(home, (u32)8, r64);
            else if (w == (u32)4)
                movFromHome(home, (u32)4, r32);
            else
                _out.appendFormat("\t%s\t%s, %s\n", ext, r32.cString(), regView(home, w).cString());
            return;
            }
        if (!hasSlot(v))
            _out.appendFormat("\txor\t%s, %s\n", r64.cString(), r64.cString());
        else if (w >= (u32)8)
            _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", r64.cString(), slotOf(v));
        else if (w == (u32)4)
            _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", r32.cString(), slotOf(v));
        else
            _out.appendFormat("\t%s\t%s, %s [rbp-%lu]\n", ext, r32.cString(),
                              sizeKw(w).cString(), slotOf(v));
        }

    static Array* sysvArgRegs32(void)
        {
        Array* a = new Array();
        a.add((Object*)String.withCString("edi"));
        a.add((Object*)String.withCString("esi"));
        a.add((Object*)String.withCString("edx"));
        a.add((Object*)String.withCString("ecx"));
        a.add((Object*)String.withCString("r8d"));
        a.add((Object*)String.withCString("r9d"));
        return a;
        }

    // ── Addresses and memory ─────────────────────────────────────────────
    Map* _fold; // an addr result -> the addr insn folded into it
    Map* _zxIdx; // a ZExt result read only as a folded address's index -> the ZExt (never emitted)

    bool isFolded(IRValue* v)
        {
        return _fold != (Map*)0 && v != (IRValue*)0 && _fold.get((Hashable*)v) != (Object*)0;
        }

    void emitAddrOf(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* o = (IROperand*)n.ops().get((u32)0);
        if (o.kind() == (u8)OPK_SYM)
            {
            String* nm = safeSym(o.name());
            if ((symbolIsExtern(o.name()) || symbolIsInterposed(o.name()) || functionIsImported(o.name()) || symbolIsLarge(o.name())) && !_win64)
                {
                // Imported from another shared object — an imported class's
                // vtable, say, or a function with no body here (another
                // library's Base$dealloc for `new Base[N]`). Its address is not
                // fixed at static-link time, so it comes FROM the GOT rather
                // than a direct RIP-relative form. A static link relaxes the
                // load back to the lea when the image defines the symbol.
                _out.appendFormat("\tmov\trax, [rip+%s@GOTPCREL]\n", nm.cString());
                }
            else if (_win64 && symbolIsInterposed(o.name()))
                {
                // State shared with every library that carries it (#1696): its
                // address is the content of this library's word for it, which
                // the DLL's entry point points at the copy the program uses.
                _out.appendFormat("\tmov\trax, [rip+__xcc_sh_%s]\n", nm.cString());
                }
            else if (_win64 && symbolIsExternData(o.name()))
                {
                // DATA from a DLL (a library's standard-library state): its
                // address is the content of its import-table slot, `__imp_X`.
                _out.appendFormat("\tmov\trax, [rip+__imp_%s]\n", nm.cString());
                }
            else
                {
                _out.appendFormat("\tlea\trax, [rip+%s]\n", nm.cString());
                }
            }
        else if (o.kind() == (u8)OPK_USE && hasSlot(o.val()))
            {
            _out.appendFormat("\tlea\trax, [rbp-%lu]\n", slotOf(o.val()));
            // A large array: rounded up to its 64-byte boundary (alignedArrays).
            if (_aligned != (Map*)0 && _aligned.get((Hashable*)o.val()) != (Object*)0)
                _out.appendCString("\tadd\trax, 63\n\tand\trax, -64\n");
            }
        else
            {
            _out.appendCString("\txor\teax, eax\n");
            }
        store((u8)'a', n.res());
        }

    // A function symbol with no function of that name DEFINED in this module:
    // a prototype, or a method of a class imported from another library.
    bool functionIsImported(String* name)
        {
        if (_m == (IRModule*)0)
            return false;
        IRSymbol* sym = symNamed(name);
        if (sym == (IRSymbol*)0 || !sym.isFunc())
            return false;
        return _funcDefined.get((Hashable*)name) == (Object*)0;
        }

    // The first module symbol called name, or 0.
    IRSymbol* symNamed(String* name)
        {
        if (_symIdxFor != _m || _symIdxSyms != _m.syms().count() || _symIdxFuncs != _m.funcs().count())
            {
            _symByName = new Map();
            _funcDefined = new Map();
            for (u32 i = (u32)0; i < _m.syms().count(); i = i + (u32)1)
                {
                IRSymbol* s = (IRSymbol*)_m.syms().get(i);
                if (s.name() != (String*)0 && _symByName.get((Hashable*)s.name()) == (Object*)0)
                    _symByName.set((Hashable*)s.name(), (Object*)s);
                }
            for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
                {
                String* fnm = ((IRFunc*)_m.funcs().get(i)).name();
                if (fnm != (String*)0)
                    _funcDefined.set((Hashable*)fnm, (Object*)fnm);
                }
            _symIdxFor = _m;
            _symIdxSyms = _m.syms().count();
            _symIdxFuncs = _m.funcs().count();
            }
        return name == (String*)0 ? (IRSymbol*)0 : (IRSymbol*)_symByName.get((Hashable*)name);
        }

    // An extern DATA global: on win64 one from a DLL (a library's
    // standard-library state), reached through its import-table slot.
    bool symbolIsExternData(String* name)
        {
        if (_m == (IRModule*)0)
            return false;
        IRSymbol* s = symNamed(name);
        return s != (IRSymbol*)0 && s.isExtern() && s.kind() == (u8)SYM_DATAGLOBAL && s.attr(String.withCString("dllimport"));
        }

    // A data global of 1 GiB or more (#646): the ELF links lay these after all
    // other data, where a 32-bit RIP-relative offset may not reach, so its
    // address comes from its GOT slot, which holds the whole 64 bits. Not on
    // win64, whose image cannot hold one past its reach anyway (#1739).
    bool symbolIsLarge(String* name)
        {
        if (_m == (IRModule*)0)
            return false;
        IRSymbol* s = symNamed(name);
        if (s == (IRSymbol*)0 || s.kind() != (u8)SYM_DATAGLOBAL || !isAggTy(s.globalTy()))
            return false;
        IRLayout* l = layoutOf(s.globalTy());
        return !_win64 && l != (IRLayout*)0 && l.size64() >= (u64)$40000000;
        }

    // Shared with the other images that carry it (#1696): reached through the
    // GOT, as an import is, so the loader's choice of definition is the one used.
    bool symbolIsInterposed(String* name)
        {
        if (_m == (IRModule*)0)
            return false;
        IRSymbol* s = symNamed(name);
        return s != (IRSymbol*)0 && s.attr(String.withCString("interpose"));
        }

    bool symbolIsExtern(String* name)
        {
        if (_m == (IRModule*)0)
            return false;
        IRSymbol* s = symNamed(name);
        return s != (IRSymbol*)0 && s.isExtern();
        }

    // addr = base + index * stride, the stride being the base pointee's NATIVE
    // width — a pointer element is 8 bytes here, not the front end's 2 or 4.
    void emitElementAddr(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        if (isFolded(n.res()))
            return; // folded into its Load
        IROperand* b = (IROperand*)n.ops().get((u32)0);
        u32 stride = (u32)1;
        if (b.kind() == (u8)OPK_USE && b.val() != (IRValue*)0)
            {
            String* pte = pointeeOf(b.val().ty());
            if (pte != (String*)0)
                stride = fieldWidth(pte);
            }
        if (stride == (u32)0)
            stride = (u32)1;
        // A CONSTANT index folds into the displacement, and a HOMED base is
        // already in a register, so `p + 4` is one lea. It used to be four
        // instructions —
        //   mov rax, <base> ; mov rcx, 4 ; lea rax, [rax+rcx*4] ; mov <dst>, rax
        // — and mem_copy's vectorised body was mostly that: eight instructions
        // of addressing for four of work, twice per unrolled copy.
        String* rh = homeOf(n.res());
        if (rh != (String*)0 && isXmmHome(rh))
            rh = (String*)0; // an address never lives in an xmm
        String* dst = rh != (String*)0 ? rh : String.withCString("rax");
        String* bh = (String*)0;
        if (b.kind() == (u8)OPK_USE && b.val() != (IRValue*)0)
            bh = homeOf(b.val());
        if (bh != (String*)0 && isXmmHome(bh))
            bh = (String*)0;
        String* bReg = bh;
        if (bReg == (String*)0)
            {
            loadZX(b, (u8)'a');
            bReg = String.withCString("rax");
            }
        IROperand* ix = (IROperand*)n.ops().get((u32)1);
        if (ix.kind() == (u8)OPK_IMMI)
            {
            i64 disp = ix.imm() * (i64)stride;
            if (disp == (i64)0)
                {
                if (!dst.equals(bReg))
                    _out.appendFormat("\tmov\t%s, %s\n", dst.cString(), bReg.cString());
                }
            else
                {
                // appendFormat understands ONE `l`, so its widest integer is 32
                // bits and it has no `%+` — `%+lld` came out literally. Build
                // the signed displacement by hand, as the printer does.
                _out.appendCString("\tlea\t");
                _out.append(dst);
                _out.appendCString(", [");
                _out.append(bReg);
                if (disp >= (i64)0)
                    _out.appendCString("+");
                _out.append(String.withI64(disp));
                _out.appendCString("]\n");
                }
            }
        else
            {
            // rcx is emission scratch and never a home, so loading the index
            // into it cannot disturb a homed base.
            loadIndex(ix, (u8)'c');
            if (stride == (u32)1 || stride == (u32)2 || stride == (u32)4 || stride == (u32)8)
                _out.appendFormat("\tlea\t%s, [%s + rcx*%lu]\n", dst.cString(), bReg.cString(), stride);
            else
                {
                _out.appendFormat("\timul\trcx, rcx, %lu\n", stride);
                _out.appendFormat("\tlea\t%s, [%s + rcx]\n", dst.cString(), bReg.cString());
                }
            }
        if (rh == (String*)0)
            store((u8)'a', n.res());
        }

    void emitFieldAddr(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        if (isFolded(n.res()))
            return;
        u32 off = fieldByteOffset(n);
        // Same as ElementAddr: a homed base needs no load, and the offset is a
        // displacement rather than a separate add.
        IROperand* b0 = (IROperand*)n.ops().get((u32)0);
        String* rh = homeOf(n.res());
        if (rh != (String*)0 && isXmmHome(rh))
            rh = (String*)0;
        String* dst = rh != (String*)0 ? rh : String.withCString("rax");
        String* bh = (String*)0;
        if (b0.kind() == (u8)OPK_USE && b0.val() != (IRValue*)0)
            bh = homeOf(b0.val());
        if (bh != (String*)0 && isXmmHome(bh))
            bh = (String*)0;
        String* bReg = bh;
        if (bReg == (String*)0)
            {
            loadZX(b0, (u8)'a');
            bReg = String.withCString("rax");
            }
        if (off != (u32)0)
            _out.appendFormat("\tlea\t%s, [%s+%lu]\n", dst.cString(), bReg.cString(), off);
        else if (!dst.equals(bReg))
            _out.appendFormat("\tmov\t%s, %s\n", dst.cString(), bReg.cString());
        if (rh == (String*)0)
            store((u8)'a', n.res());
        }

    u32 fieldByteOffset(IRInsn* n)
        {
        IROperand* b = (IROperand*)n.ops().get((u32)0);
        IROperand* ix = (IROperand*)n.ops().get((u32)1);
        if (b.kind() != (u8)OPK_USE || b.val() == (IRValue*)0)
            return (u32)0;
        if (ix.kind() != (u8)OPK_IMMI)
            return (u32)0;
        IRLayout* l = layoutOf(pointeeOf(b.val().ty()));
        if (l == (IRLayout*)0)
            return (u32)0;
        u32 idx = (u32)ix.imm();
        if (idx >= l.fieldCount())
            return (u32)0;
        return fieldOffset(l, idx);
        }

    // The memory operand for a folded address: `[base + idx*s]` or
    // `[base + off]`. A homed pointer base is used directly (it is 64-bit
    // valid); an unhomed one zero-extends into rax. The INDEX is always
    // zero- or sign-extended into rcx, because a memory operand uses the whole
    // 64-bit index and dirty high bits from a homed 32-bit one would corrupt
    // the address. Base first, then index.
    static bool blockHasInsn(Array* ins, IRInsn* n)
        {
        for (u32 i = (u32)0; i < ins.count(); i = i + (u32)1)
            if ((IRInsn*)ins.get(i) == n)
                return true;
        return false;
        }

    String* foldedMemOp(IRInsn* ea)
        {
        IROperand* bop = (IROperand*)ea.ops().get((u32)0);
        String* bhome = bop.kind() == (u8)OPK_USE ? homeOf(bop.val()) : (String*)0;
        String* baseReg;
        if (bhome != (String*)0)
            baseReg = regView(bhome, (u32)8);
        else
            {
            loadZX(bop, (u8)'a');
            baseReg = String.withCString("rax");
            }
        if (ea.isOp(opFieldAddr))
            {
            u32 off = fieldByteOffset(ea);
            String* o = String.withCString("[");
            o.append(baseReg);
            if (off != (u32)0)
                o.appendFormat(" + %lu]", off);
            else
                o.appendCString("]");
            return o;
            }
        u32 stride = (u32)1;
        if (bop.kind() == (u8)OPK_USE && bop.val() != (IRValue*)0)
            {
            String* pte = pointeeOf(bop.val().ty());
            if (pte != (String*)0)
                stride = fieldWidth(pte);
            }
        if (stride == (u32)0)
            stride = (u32)1;

        // A HOMED UNSIGNED 32-bit index is the index register directly, with no
        // staging mov: on x86-64 every write to a 32-bit register zero-extends
        // into its 64-bit half, so a home last written as `mov r12d, ...` already
        // has the clean upper bits the rcx zero-extend was establishing.
        //
        // ONLY unsigned, only width 4. A signed narrow index still goes through
        // loadIndex's movsxd — a negative i32 homed by a 32-bit write reads as a
        // huge POSITIVE 64-bit index, addressing outside the object.
        String* idxReg = (String*)0;
        IROperand* iop = (IROperand*)ea.ops().get((u32)1);
        // A CONSTANT index is a displacement, as the standalone ElementAddr
        // already makes it; it went through `mov rcx, K` and a scaled index.
        if (iop.kind() == (u8)OPK_IMMI)
            {
            i64 disp = iop.imm() * (i64)stride;
            String* o = String.withCString("[");
            o.append(baseReg);
            if (disp != (i64)0)
                o.appendFormat("%+lld]", disp);
            else
                o.appendCString("]");
            return o;
            }
        // A ZExt left unemitted (_zxIdx): its 32-bit source, zero-extended
        // by the write that made it, or by the 32-bit load from its slot.
        IRInsn* zx = iop.kind() == (u8)OPK_USE && iop.val() != (IRValue*)0 && _zxIdx != (Map*)0
                         ? (IRInsn*)_zxIdx.get((Hashable*)iop.val())
                         : (IRInsn*)0;
        if (zx != (IRInsn*)0)
            {
            IROperand* zs = (IROperand*)zx.ops().get((u32)0);
            String* zh = homeOf(zs.val());
            if (zh != (String*)0 && !isXmmHome(zh))
                idxReg = regView(zh, (u32)8);
            else
                {
                loadZX(zs, (u8)'c');
                idxReg = String.withCString("rcx");
                }
            }
        else if (iop.kind() == (u8)OPK_USE && iop.val() != (IRValue*)0)
            {
            IRValue* iv = iop.val();
            String* ihome = homeOf(iv);
            u32 iw = fieldWidth(iv.ty());
            if (ihome != (String*)0 && iw == (u32)4
                && (!isSignedTy(iv.ty()) || (_nonNeg != (Map*)0 && _nonNeg.get((Hashable*)iv) != (Object*)0)))
                idxReg = regView(ihome, (u32)8);
            }
        if (idxReg == (String*)0)
            {
            loadIndex(iop, (u8)'c');
            idxReg = String.withCString("rcx");
            }
        String* o = String.withCString("[");
        o.append(baseReg);
        o.appendFormat(" + %s*%lu]", idxReg.cString(), stride);
        return o;
        }

    void emitLoad(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        if (isFolded(n.res()))
            return; // read by the VSplat it feeds
        IROperand* p = (IROperand*)n.ops().get((u32)0);
        String* rt = n.res().ty();
        if (p.kind() == (u8)OPK_USE && isFolded(p.val()) && !isAggTy(rt))
            {
            String* memop = foldedMemOp((IRInsn*)_fold.get((Hashable*)p.val()));
            // A FLOAT loads straight into an xmm. It used to go through a
            // general register and then movd/movq across — two instructions and
            // a domain crossing for what movss/movsd does in one.
            if (CgCommon.isFloatTy(rt))
                {
                String* Df = fdstFor(n.res(), (IROperand*)0, (IROperand*)0);
                _out.appendFormat("\tmov%s\t%s, %s\n",
                                  IRType.is(rt, tyF64) ? "sd" : "ss",
                                  Df.cString(), memop.cString());
                storeF(Df, n.res());
                return;
                }
            u32 w = widthOfValue(n.res());
            if (loadHome(n.res(), memop, w))
                return;
            _out.appendFormat("\tmov\t%s, %s\n", reg((u8)'d', w).cString(), memop.cString());
            store((u8)'d', n.res());
            return;
            }
        loadZX(p, (u8)'a');
        if (isAggTy(rt))
            {
            if (hasSlot(n.res()))
                copyAgg(aggSize(layoutOf(rt)), String.withCString("rax"), slotOf(n.res()), true);
            return;
            }
        if (CgCommon.isFloatTy(rt))
            {
            String* Df = fdstFor(n.res(), (IROperand*)0, (IROperand*)0);
            _out.appendFormat("\tmov%s\t%s, [rax]\n",
                              IRType.is(rt, tyF64) ? "sd" : "ss", Df.cString());
            storeF(Df, n.res());
            return;
            }
        u32 w = widthOfValue(n.res());
        if (loadHome(n.res(), String.withCString("[rax]"), w))
            return;
        _out.appendFormat("\tmov\t%s, [rax]\n", reg((u8)'c', w).cString());
        store((u8)'c', n.res());
        }

    void emitStore(IRInsn* n)
        {
        if (n.ops().count() < (u32)2)
            return;
        IROperand* p = (IROperand*)n.ops().get((u32)0);
        IROperand* v = (IROperand*)n.ops().get((u32)1);
        String* vt = v.kind() == (u8)OPK_USE && v.val() != (IRValue*)0 ? v.val().ty() : (String*)0;
        if (p.kind() == (u8)OPK_USE && isFolded(p.val()) && !isAggTy(vt))
            {
            u32 w = vt == (String*)0 ? (u32)4 : widthOfValue(v.val());
            // A FLOAT goes straight out of an xmm. Its source is chosen before
            // the address is formed, as rdx is below — though an xmm could not
            // be clobbered by the rax/rcx address scratch in any case.
            if (CgCommon.isFloatTy(vt))
                {
                String* Sf = fsrcForStore(v);
                String* memopF = foldedMemOp((IRInsn*)_fold.get((Hashable*)p.val()));
                _out.appendFormat("\tmov%s\t%s, %s\n",
                                  IRType.is(vt, tyF64) ? "sd" : "ss",
                                  memopF.cString(), Sf.cString());
                return;
                }
            // The value goes to rdx FIRST: rdx is never a home register nor one
            // of the address computation's rax/rcx scratch, so forming the
            // address afterwards cannot clobber it.
            load(v, (u8)'d');
            String* memop = foldedMemOp((IRInsn*)_fold.get((Hashable*)p.val()));
            _out.appendFormat("\tmov\t%s, %s\n", memop.cString(), reg((u8)'d', w).cString());
            return;
            }
        loadZX(p, (u8)'a');
        if (isAggTy(vt))
            {
            if (hasSlot(v.val()))
                copyAgg(aggSize(layoutOf(vt)), String.withCString("rax"), slotOf(v.val()), false);
            return;
            }
        if (CgCommon.isFloatTy(vt))
            {
            String* Sf = fsrcForStore(v);
            _out.appendFormat("\tmov%s\t[rax], %s\n",
                              IRType.is(vt, tyF64) ? "sd" : "ss", Sf.cString());
            return;
            }
        u32 w = vt == (String*)0 ? (u32)4 : widthOfValue(v.val());
        load(v, (u8)'c');
        _out.appendFormat("\tmov\t[rax], %s\n", reg((u8)'c', w).cString());
        }

    // ── Atomics (C and C++) ──────────────────────────────────────────────
    //
    // x86-64's ordering is strong enough that every load is an acquire and
    // every store a release: only a seq_cst store (xchg) and a seq_cst fence
    // (mfence) need more than the plain instruction, and a locked
    // instruction is a full barrier. The address in rax (rdx where
    // cmpxchg wants rax), the operand in rcx.
    void emitAtomic(IRInsn* n, u16 op)
        {
        if (op == opFence)
            {
            if (n.ops().count() >= (u32)2 && ((IROperand*)n.ops().get((u32)0)).imm() == (i64)ATOMIC_SEQCST
                && ((IROperand*)n.ops().get((u32)1)).imm() == (i64)0)
                _out.appendCString("\tmfence\n");
            return;
            }
        IROperand* p = (IROperand*)n.ops().get((u32)0);
        if (op == opAtomicStore)
            {
            IROperand* v = (IROperand*)n.ops().get((u32)1);
            u32 w = v.kind() == (u8)OPK_USE && v.val() != (IRValue*)0 ? widthOfValue(v.val()) : (u32)8;
            loadZX(p, (u8)'a');
            load(v, (u8)'c');
            bool sc = ((IROperand*)n.ops().get((u32)2)).imm() == (i64)ATOMIC_SEQCST;
            _out.appendFormat(sc ? "\txchg\t[rax], %s\n" : "\tmov\t[rax], %s\n", reg((u8)'c', w).cString());
            return;
            }
        if (n.res() == (IRValue*)0)
            return;
        u32 w = widthOfValue(n.res());
        String* C = reg((u8)'c', w);
        String* A = reg((u8)'a', w);
        if (op == opAtomicLoad)
            {
            loadZX(p, (u8)'a');
            _out.appendFormat("\tmov\t%s, [rax]\n", C.cString());
            store((u8)'c', n.res());
            return;
            }
        if (op == opCmpXchg)
            {
            loadZX(p, (u8)'a');
            _out.appendCString("\tmov\trdx, rax\n");
            load((IROperand*)n.ops().get((u32)2), (u8)'c');
            load((IROperand*)n.ops().get((u32)1), (u8)'a');
            _out.appendFormat("\tlock cmpxchg\t[rdx], %s\n", C.cString());
            store((u8)'a', n.res());
            return;
            }
        // AtomicRMW
        IROperand* v = (IROperand*)n.ops().get((u32)1);
        i64 kind = ((IROperand*)n.ops().get((u32)2)).imm();
        loadZX(p, (u8)'a');
        if (kind == (i64)ATOMIC_RMW_XCHG || kind == (i64)ATOMIC_RMW_ADD || kind == (i64)ATOMIC_RMW_SUB)
            {
            load(v, (u8)'c');
            if (kind == (i64)ATOMIC_RMW_XCHG)
                _out.appendFormat("\txchg\t[rax], %s\n", C.cString());
            else
                {
                if (kind == (i64)ATOMIC_RMW_SUB)
                    _out.appendFormat("\tneg\t%s\n", C.cString());
                _out.appendFormat("\tlock xadd\t[rax], %s\n", C.cString());
                }
            store((u8)'c', n.res());
            return;
            }
        // and/or/xor: the old value in rax, the new one made in rcx, until
        // the exchange finds memory unchanged.
        u32 lbl = _arcLabel;
        _arcLabel = _arcLabel + (u32)1;
        u8* mn = kind == (i64)ATOMIC_RMW_AND ? "and" : (kind == (i64)ATOMIC_RMW_OR ? "or" : "xor");
        _out.appendCString("\tmov\trdx, rax\n");
        _out.appendFormat("\tmov\t%s, [rdx]\n", A.cString());
        _out.appendFormat(".L_atom_%lu:\n", lbl);
        load(v, (u8)'c');
        _out.appendFormat("\t%s\t%s, %s\n", mn, C.cString(), A.cString());
        _out.appendFormat("\tlock cmpxchg\t[rdx], %s\n", C.cString());
        _out.appendFormat("\tjne\t.L_atom_%lu\n", lbl);
        store((u8)'a', n.res());
        }

    // Block-copy between a pointer and a frame slot whose byte 0 is at
    // [rbp-slotOff], in 8/4/2/1-byte chunks through rcx.
    void copyAgg(u32 size, String* ptrReg, u32 slotOff, bool toSlot)
        {
        u32 o = (u32)0;
        while (o < size)
            {
            u32 c = (size - o >= (u32)8) ? (u32)8
                                         : ((size - o >= (u32)4) ? (u32)4
                                                                 : ((size - o >= (u32)2) ? (u32)2 : (u32)1));
            String* r = reg((u8)'c', c);
            String* mem = String.withCString("[");
            mem.append(ptrReg);
            mem.appendFormat("+%lu]", o);
            String* frm = String.withCString("[rbp-");
            frm.appendFormat("%lu]", slotOff - o);
            String* src = toSlot ? mem : frm;
            String* dst = toSlot ? frm : mem;
            _out.appendFormat("\tmov\t%s, %s\n\tmov\t%s, %s\n", r.cString(), src.cString(),
                              dst.cString(), r.cString());
            o = o + c;
            }
        }

    // ── Control flow ─────────────────────────────────────────────────────
    void emitTerminator(IRFunc* fn, IRBlock* bb, IRInsn* t)
        {
        u16 op = t.opc();
        if (op == opInvoke)
            {
            emitInvoke(fn, bb, t);
            return;
            }
        if (op == opResume)
            {
            // The exception goes on to the caller.
            load((IROperand*)t.ops().get((u32)0), (u8)'a');
            _out.appendFormat("\tmov\t%s, rax\n\tcall\t_Unwind_Resume\n\tud2\n", _win64 ? "rcx" : "rdi");
            return;
            }
        if (op == opReturn)
            {
            emitReturn(fn, t);
            return;
            }
        if (op == opBranch)
            {
            emitBranch(fn, bb, t);
            return;
            }
        if (op == opCondBranch)
            {
            emitCondBranch(fn, bb, t);
            return;
            }
        // A failed CHECKED downcast `(T*)p` lands here, and it IS reachable.
        // Falling out through the epilogue meant the cast silently succeeded
        // with a mistyped pointer and the function RETURNED — so on the hosts a
        // failed cast exited 0 and looked like a clean run. Fixed in the
        // reference first, then here.
        if (op == opUnreachable)
            {
            _out.appendCString("\tud2\n");
            return;
            }
        // Any other terminator still falls out through the epilogue: the block
        // has to END.
        emitEpilogue();
        }

    // Zero the whole frame, [rsp, rsp + frame), before the epilogue lets it go
    // (#1605). Up to 1 KB as straight-line stores; past that, a loop whose
    // trip count is the frame's size. A frame whose size SEH settles later
    // (finishSeh) takes the loop, to the size it puts in. As the reference's
    // emitFrameScrub:fn:out:.
    void emitFrameScrub(void)
        {
        if (!(_fn.constantTime() || _fn.scrubFrame()))
            return;
        String* nm = safeSym(_fn.name());
        if (_seh)
            {
            _scrubN = _scrubN + (u32)1;
            _out.appendFormat("\tmov\tr11, rsp\n\tlea\tr10, [rsp+@@XC_SEH_TOTAL@@]\n.L%s_scrub_%lu:\n\tmov\tqword ptr [r11], 0\n"
                              "\tadd\tr11, 8\n\tcmp\tr11, r10\n\tjb\t.L%s_scrub_%lu\n",
                              nm.cString(), _scrubN, nm.cString(), _scrubN);
            return;
            }
        if (_frame == (u32)0)
            return;
        if (_frame <= (u32)1024)
            {
            for (u32 o = (u32)0; o < _frame; o = o + (u32)8)
                _out.appendFormat("\tmov\tqword ptr [rsp+%lu], 0\n", o);
            return;
            }
        _scrubN = _scrubN + (u32)1;
        _out.appendFormat("\tmov\tr11, rsp\n\tlea\tr10, [rsp+%lu]\n.L%s_scrub_%lu:\n\tmov\tqword ptr [r11], 0\n"
                          "\tadd\tr11, 8\n\tcmp\tr11, r10\n\tjb\t.L%s_scrub_%lu\n",
                          _frame, nm.cString(), _scrubN, nm.cString(), _scrubN);
        }

    void emitEpilogue(void)
        {
        // The canary first: r11 and the flags are all it touches, so the
        // return value in rax/rdx/xmm0 is left alone.
        if (_canary)
            {
            _canaryN = _canaryN + (u32)1;
            String* nm = safeSym(_fn.name());
            _out.appendFormat("\tmov\tr11, qword ptr [rbp-8]\n\tcmp\tr11, qword ptr [rip + __xt_stack_guard]\n"
                              "\tje\t.L%s_canary_%lu\n\tcall\t__xt_stack_fail\n.L%s_canary_%lu:\n",
                              nm.cString(), _canaryN, nm.cString(), _canaryN);
            }
        emitHomeRestore();
        emitFrameScrub();
        if (_seh)
            _out.appendCString("\tadd\trsp, @@XC_SEH_TOTAL@@\n");
        else if (_frame != (u32)0)
            _out.appendFormat("\tadd\trsp, %lu\n", _frame);
        _out.appendCString("\tpop\trbp\n\tret\n");
        }

    // In a STABLE order — the reference enumerated a dictionary here, so the
    // restore sequence came out in Foundation's hash order and did not even
    // match the prologue's save order (#947).
    void emitHomeRestore(void)
        {
        Array* order = sortedRegs(_homeSaves);
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* r = (String*)order.get(i);
            _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", r.cString(),
                              ((Number*)_homeSaveOff.get((Hashable*)r)).asU32());
            }
        for (u32 i = (u32)0; _xmmSaves != (Array*)0 && i < _xmmSaves.count(); i = i + (u32)1)
            {
            String* x = (String*)_xmmSaves.get(i);
            _out.appendFormat("\tmovups\t%s, [rbp-%lu]\n", x.cString(),
                              ((Number*)_xmmSaveOff.get((Hashable*)x)).asU32());
            }
        }

    Array* _xmmSaves;   // Win64: the callee-saved xmm6-xmm15 this function uses
    Map* _xmmSaveOff;   // each one's [rbp-off]

    // Does any float home or vector register here use register number r
    // (xmmR, ymmR or zmmR)?
    // Whether vector code in this function uses register r: a vector value's
    // own, or the remat and spill scratch xmm12-xmm15 once anything was given
    // up. Not the homes, which assignHomes has yet to make (as the reference).
    bool vecTakesXmm(u32 r)
        {
        if (r >= (u32)12 && r <= (u32)15
            && ((_vRemat != (Map*)0 && _vRemat.count() > (u32)0) || (_vSpill != (Map*)0 && _vSpill.count() > (u32)0)))
            return true;
        if (_vec == (Map*)0)
            return false;
        String* want = String.withU32(r);
        Array* vk = _vec.allKeys();
        for (u32 i = (u32)0; i < vk.count(); i = i + (u32)1)
            {
            String* g = (String*)_vec.get((Hashable*)vk.get(i));
            if (g != (String*)0 && g.byteLength() >= (u32)4 && g.substringFromByte((u32)3).equals(want))
                return true;
            }
        return false;
        }

    bool usesVecRegNumber(u32 r)
        {
        // The remat and spill scratch, named only while an instruction is
        // emitted: in use whenever anything was given up.
        if (r >= (u32)12 && r <= (u32)15
            && ((_vRemat != (Map*)0 && _vRemat.count() > (u32)0) || (_vSpill != (Map*)0 && _vSpill.count() > (u32)0)))
            return true;
        String* want = String.withU32(r);
        Array* regs = new Array();
        if (_homing != (Homing*)0)
            {
            Map* hm = _homing.homes();
            Array* hk = hm.allKeys();
            for (u32 i = (u32)0; i < hk.count(); i = i + (u32)1)
                regs.add(hm.get((Hashable*)hk.get(i)));
            }
        if (_vec != (Map*)0)
            {
            Array* vk = _vec.allKeys();
            for (u32 i = (u32)0; i < vk.count(); i = i + (u32)1)
                regs.add(_vec.get((Hashable*)vk.get(i)));
            }
        for (u32 i = (u32)0; i < regs.count(); i = i + (u32)1)
            {
            String* g = (String*)regs.get(i);
            if (g == (String*)0 || g.byteLength() < (u32)4)
                continue;
            String* pre = g.substringBytes((u32)0, (u32)3);
            if (!pre.equals(String.withCString("xmm")) && !pre.equals(String.withCString("ymm"))
                && !pre.equals(String.withCString("zmm")))
                continue;
            if (g.substringFromByte((u32)3).equals(want))
                return true;
            }
        return false;
        }

    static Array* sortedRegs(Array* a)
        {
        Array* o = new Array();
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            o.add(a.get(i));
        for (u32 i = (u32)1; i < o.count(); i = i + (u32)1)
            {
            Object* cur = o.get(i);
            u32 j = i;
            while (j > (u32)0 && ((String*)o.get(j - (u32)1)).compare((String*)cur) > (i32)0)
                {
                o.set(j, o.get(j - (u32)1));
                j = j - (u32)1;
                }
            o.set(j, cur);
            }
        return o;
        }

    void emitReturn(IRFunc* fn, IRInsn* t)
        {
        for (u32 i = (u32)0; i < t.ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)t.ops().get(i);
            IRValue* v = o.kind() == (u8)OPK_USE ? o.val() : (IRValue*)0;
            if (v != (IRValue*)0 && isMemTy(v.ty()))
                continue;
            if (v != (IRValue*)0 && isAggTy(v.ty()))
                {
                // Hidden sret (Win64 >8B, System V >16B MEMORY class): the
                // slot is set for either ABI, and both require rax = the
                // sret pointer on return.
                if (_sretOff != (u32)0)
                    returnAggViaSret(v);
                else
                    aggToRetRegs(v);
                break;
                }
            if (v != (IRValue*)0 && CgCommon.isFloatTy(v.ty()))
                {
                loadF(o, String.withCString("xmm0"));
                break;
                }
            load(o, (u8)'a');
            break;
            }
        emitEpilogue();
        }

    void emitBranch(IRFunc* fn, IRBlock* bb, IRInsn* t)
        {
        if (t.ops().count() < (u32)1)
            return;
        IROperand* o = (IROperand*)t.ops().get((u32)0);
        if (o.kind() != (u8)OPK_BLOCK)
            return;
        phiEdges(fn, bb, o.blk());
        _out.appendFormat("\tjmp\t%s\n", blockLabel(fn, o.blk()).cString());
        }

    void emitCondBranch(IRFunc* fn, IRBlock* bb, IRInsn* t)
        {
        IROperand* cond = (IROperand*)0;
        IRBlock* tb = (IRBlock*)0;
        IRBlock* fb = (IRBlock*)0;
        for (u32 i = (u32)0; i < t.ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)t.ops().get(i);
            if (o.kind() == (u8)OPK_BLOCK)
                {
                if (tb == (IRBlock*)0)
                    tb = o.blk();
                else if (fb == (IRBlock*)0)
                    fb = o.blk();
                }
            else if (cond == (IROperand*)0)
                {
                cond = o;
                }
            }
        // Phi copies per edge first: they decide where each edge may go.
        String* saved = _out;
        String* tcopies = new String();
        String* fcopies = new String();
        if (tb != (IRBlock*)0)
            {
            _out = tcopies;
            phiEdges(fn, bb, tb);
            }
        if (fb != (IRBlock*)0)
            {
            _out = fcopies;
            phiEdges(fn, bb, fb);
            }
        _out = saved;
        // ONE conditional jump, straight to its block (2026-11-01, sieve). It
        // was `jcc .Lf; jmp T; .Lf: jmp F`, so the path into the next block
        // took a branch either way. Which edge jumps:
        //   1. a BACK edge with copies (a loop latch) is the hot one: jump to
        //      the other edge, and the copies go inline before the jmp back
        //      (one taken branch per iteration, as before);
        //   2. otherwise, an edge to the NEXT block falls through with its
        //      copies inline, and the jump goes to the other (sort_small's
        //      inner while: the exit's copies must not put a jump on the
        //      way into the loop body);
        //   3. neither next: jump to the edge with no copies, the other's
        //      copies inline, then a jmp.
        // A jumped edge with copies goes through a stub after the function.
        // As the reference.
        u32 bi = (u32)0;
        while (bi < fn.blocks().count() && (IRBlock*)fn.blocks().get(bi) != bb)
            bi = bi + (u32)1;
        IRBlock* nxt = bi + (u32)1 < fn.blocks().count() ? (IRBlock*)fn.blocks().get(bi + (u32)1) : (IRBlock*)0;
        bool tc = tcopies.byteLength() > (u32)0;
        bool fc = fcopies.byteLength() > (u32)0;
        u32 nbk = fn.blocks().count();
        u32 ti = nbk;
        u32 fi = nbk;
        for (u32 q = (u32)0; q < nbk; q = q + (u32)1)
            {
            IRBlock* qb = (IRBlock*)fn.blocks().get(q);
            if (qb == tb && ti == nbk)
                ti = q;
            if (qb == fb && fi == nbk)
                fi = q;
            }
        bool tBack = tc && ti < nbk && bi < nbk && ti <= bi;
        bool fBack = fc && fi < nbk && bi < nbk && fi <= bi;
        bool jumpToFalse = false;
        if (tBack != fBack)
            jumpToFalse = tBack;
        else if (nxt == tb && tb != fb)
            jumpToFalse = true;
        else if (nxt == fb)
            jumpToFalse = false;
        else
            jumpToFalse = tc && !fc;
        if (tb == (IRBlock*)0 || fb == (IRBlock*)0)
            jumpToFalse = false;
        IRBlock* jb = jumpToFalse ? fb : tb;
        IRBlock* lb = jumpToFalse ? tb : fb;
        String* jcopies = jumpToFalse ? fcopies : tcopies;
        String* lcopies = jumpToFalse ? tcopies : fcopies;
        String* jlab = jb != (IRBlock*)0 ? blockLabel(fn, jb) : (String*)0;
        if (jb != (IRBlock*)0 && jcopies.byteLength() > (u32)0)
            {
            String* stub = String.withCString(".Le_");
            stub.append(fn.name());
            stub.appendCString("_");
            stub.append(bb.name());
            if (_edgeStubs != (String*)0)
                {
                _edgeStubs.appendFormat("%s:\n", stub.cString());
                _edgeStubs.append(jcopies);
                _edgeStubs.appendFormat("\tjmp\t%s\n", jlab.cString());
                }
            jlab = stub;
            }
        IRInsn* fcmp = bb.insns().count() > (u32)0
                           ? (IRInsn*)bb.insns().get(bb.insns().count() - (u32)1)
                           : (IRInsn*)0;
        bool fused = cond != (IROperand*)0 && cond.kind() == (u8)OPK_USE && inFused(cond.val()) && fcmp != (IRInsn*)0 && fcmp.res() == cond.val();
        if (jb != (IRBlock*)0 && fused)
            {
            // The ICmp already emitted its cmp and the flags are still set: no
            // boolean, no test.
            String* j = jumpToFalse ? jccForNegated(fcmp.pred()) : jccFor(fcmp.pred());
            _out.appendFormat("\t%s\t%s\n", j.cString(), jlab.cString());
            }
        else if (jb != (IRBlock*)0)
            {
            // The condition ZERO-extends: a narrow bool loaded as `mov al` leaves
            // stale high bits, and `test eax, eax` would then read a false
            // condition as non-zero.
            u32 cw = (u32)4;
            if (cond != (IROperand*)0)
                {
                loadZX(cond, (u8)'a');
                cw = condWidth(cond);
                }
            _out.appendFormat("\ttest\t%s, %s\n", reg((u8)'a', cw).cString(), reg((u8)'a', cw).cString());
            _out.appendFormat("\t%s\t%s\n", jumpToFalse ? "je" : "jne", jlab.cString());
            }
        if (lb != (IRBlock*)0)
            {
            _out.append(lcopies);
            // The fall-through peephole drops this when lb is next.
            _out.appendFormat("\tjmp\t%s\n", blockLabel(fn, lb).cString());
            }
        }

    // The jump taken when the ICmp predicate is TRUE.
    static String* jccFor(String* p)
        {
        if (p == (String*)0)
            return String.withCString("jne");
        if (p.equals(String.withCString("EQ")))
            return String.withCString("je");
        if (p.equals(String.withCString("NE")))
            return String.withCString("jne");
        if (p.equals(String.withCString("SLT")))
            return String.withCString("jl");
        if (p.equals(String.withCString("SLE")))
            return String.withCString("jle");
        if (p.equals(String.withCString("SGT")))
            return String.withCString("jg");
        if (p.equals(String.withCString("SGE")))
            return String.withCString("jge");
        if (p.equals(String.withCString("ULT")))
            return String.withCString("jb");
        if (p.equals(String.withCString("ULE")))
            return String.withCString("jbe");
        if (p.equals(String.withCString("UGT")))
            return String.withCString("ja");
        if (p.equals(String.withCString("UGE")))
            return String.withCString("jae");
        return String.withCString("jne");
        }

    static String* jccForNegated(String* p)
        {
        if (p == (String*)0)
            return String.withCString("jne");
        if (p.equals(String.withCString("EQ")))
            return String.withCString("jne");
        if (p.equals(String.withCString("NE")))
            return String.withCString("je");
        if (p.equals(String.withCString("SLT")))
            return String.withCString("jge");
        if (p.equals(String.withCString("SLE")))
            return String.withCString("jg");
        if (p.equals(String.withCString("SGT")))
            return String.withCString("jle");
        if (p.equals(String.withCString("SGE")))
            return String.withCString("jl");
        if (p.equals(String.withCString("ULT")))
            return String.withCString("jae");
        if (p.equals(String.withCString("ULE")))
            return String.withCString("ja");
        if (p.equals(String.withCString("UGT")))
            return String.withCString("jbe");
        if (p.equals(String.withCString("UGE")))
            return String.withCString("jb");
        return String.withCString("jne");
        }

    // ── Phi-edge copies ──────────────────────────────────────────────────
    void phiEdges(IRFunc* fn, IRBlock* from, IRBlock* to)
        {
        if (to == (IRBlock*)0)
            return;
        Array* dests = new Array();
        Array* srcs = new Array();
        for (u32 i = (u32)0; i < to.phis().count(); i = i + (u32)1)
            {
            IRInsn* phi = (IRInsn*)to.phis().get(i);
            if (!phi.isOp(opPhi) || phi.res() == (IRValue*)0)
                continue;
            IROperand* inc = phiSourceFrom(phi, from);
            if (inc == (IROperand*)0)
                continue;
            if (isVecTy(phi.res().ty()))
                {
                // A vector phi is coalesced onto ONE register, so the back edge
                // needs no copy; only a genuinely different register moves.
                String* dv = vecOf(phi.res());
                String* sv = inc.kind() == (u8)OPK_USE ? vecOf(inc.val()) : (String*)0;
                if (dv != (String*)0 && sv != (String*)0 && !dv.equals(sv))
                    _out.appendFormat("\t%s\t%s, %s\n", isZmm(dv) ? "vmovdqa64" : (isYmm(dv) ? "vmovdqa" : "movdqa"),
                                      dv.cString(), sv.cString());
                continue;
                }
            dests.add((Object*)phi.res());
            srcs.add((Object*)inc);
            }
        if (dests.count() == (u32)0)
            return;
        // Safe iff no copy's DEST location aliases a DIFFERENT copy's SOURCE.
        bool safe = true;
        for (u32 i = (u32)0; i < dests.count() && safe; i = i + (u32)1)
            {
            String* dloc = phiLocOf((IRValue*)dests.get(i));
            if (dloc == (String*)0)
                continue;
            for (u32 j = (u32)0; j < srcs.count() && safe; j = j + (u32)1)
                {
                if (i == j)
                    continue;
                IROperand* sj = (IROperand*)srcs.get(j);
                if (sj.kind() != (u8)OPK_USE || sj.val() == (IRValue*)0)
                    continue;
                String* sloc = phiLocOf(sj.val());
                if (sloc != (String*)0 && sloc.equals(dloc))
                    safe = false;
                }
            }
        if (safe)
            {
            for (u32 i = (u32)0; i < dests.count(); i = i + (u32)1)
                {
                // xmm to xmm is one register move. Going through rax put two
                // GPR<->XMM transfers on every loop-carried float — the
                // accumulator of a reduction, whose chain is the loop's cost.
                IROperand* src = (IROperand*)srcs.get(i);
                String* dh = homeOf((IRValue*)dests.get(i));
                String* sh = (src.kind() == (u8)OPK_USE && src.val() != (IRValue*)0) ? homeOf(src.val()) : (String*)0;
                // Coalesced: the phi and the value copied into it share a home.
                if (dh != (String*)0 && sh != (String*)0 && dh.equals(sh))
                    continue;
                if (dh != (String*)0 && sh != (String*)0
                    && dh.hasPrefix(String.withCString("xmm")) && sh.hasPrefix(String.withCString("xmm")))
                    {
                    if (!dh.equals(sh))
                        _out.appendFormat("\tmovaps\t%s, %s\n", dh.cString(), sh.cString());
                    continue;
                    }
                // A float between an xmm home and a slot is one movss/movsd,
                // not movd to eax and a mov.
                IRValue* fdv = (IRValue*)dests.get(i);
                if (CgCommon.isFloatTy(fdv.ty()) && src.kind() == (u8)OPK_USE && src.val() != (IRValue*)0)
                    {
                    if (sh != (String*)0 && isXmmHome(sh) && dh == (String*)0)
                        {
                        storeF(sh, fdv);
                        continue;
                        }
                    if (dh != (String*)0 && isXmmHome(dh) && sh == (String*)0)
                        {
                        loadF(src, dh);
                        continue;
                        }
                    }
                // An aggregate (a struct a `?:` chose, #1979) is its whole
                // size, slot to slot: through rax it was its first 8 bytes
                // alone. As the reference.
                if (isAggPhiCopy(fdv, src))
                    {
                    if (slotOf(fdv) != slotOf(src.val()))
                        {
                        _out.appendFormat("\tlea\trax, [rbp-%lu]\n", slotOf(src.val()));
                        copyAgg(aggSize(layoutOf(fdv.ty())), String.withCString("rax"), slotOf(fdv), true);
                        }
                    continue;
                    }
                // A 32- or 64-bit integer from one GPR home to another is
                // one move, not through eax (perlin's octave counter paid
                // `mov eax, edi; mov r15d, eax` on every back edge).
                u32 gw = widthOfValue(fdv);
                if (dh != (String*)0 && sh != (String*)0 && !isXmmHome(dh) && !isXmmHome(sh)
                    && gw >= (u32)4 && !CgCommon.isFloatTy(fdv.ty()))
                    {
                    u32 vw = gw >= (u32)8 ? (u32)8 : (u32)4;
                    _out.appendFormat("\tmov\t%s, %s\n", regView(dh, vw).cString(), regView(sh, vw).cString());
                    continue;
                    }
                load(src, (u8)'a');
                store((u8)'a', (IRValue*)dests.get(i));
                }
            return;
            }
        // Aliased: read EVERY source before writing ANY dest. push/pop are
        // 64-bit and balanced, so the branch point's rsp alignment is kept.
        // An aggregate goes in 8-byte pieces (its slot is a multiple of 8).
        for (u32 i = (u32)0; i < srcs.count(); i = i + (u32)1)
            {
            IROperand* s0 = (IROperand*)srcs.get(i);
            IRValue* d0 = (IRValue*)dests.get(i);
            if (isAggPhiCopy(d0, s0))
                {
                u32 n = (aggSize(layoutOf(d0.ty())) + (u32)7) & ~(u32)7;
                for (u32 o = (u32)0; o < n; o = o + (u32)8)
                    _out.appendFormat("\tpush\tqword ptr [rbp-%lu]\n", slotOf(s0.val()) - o);
                continue;
                }
            load(s0, (u8)'a');
            _out.appendCString("\tpush\trax\n");
            }
        for (u32 i = dests.count(); i > (u32)0; i = i - (u32)1)
            {
            IRValue* d0 = (IRValue*)dests.get(i - (u32)1);
            if (isAggPhiCopy(d0, (IROperand*)srcs.get(i - (u32)1)))
                {
                u32 n = (aggSize(layoutOf(d0.ty())) + (u32)7) & ~(u32)7;
                for (u32 o = n; o > (u32)0; o = o - (u32)8)
                    _out.appendFormat("\tpop\tqword ptr [rbp-%lu]\n", slotOf(d0) - (o - (u32)8));
                continue;
                }
            _out.appendCString("\tpop\trax\n");
            store((u8)'a', d0);
            }
        }

    // A phi copy of an aggregate held in frame slots on both sides (#1979).
    // As the reference.
    bool isAggPhiCopy(IRValue* dst, IROperand* src)
        {
        return isAggTy(dst.ty()) && layoutOf(dst.ty()) != (IRLayout*)0 && src.kind() == (u8)OPK_USE
               && src.val() != (IRValue*)0 && hasSlot(dst) && hasSlot(src.val());
        }

    String* phiLocOf(IRValue* v)
        {
        String* h = homeOf(v);
        if (h != (String*)0)
            return h;
        if (!hasSlot(v))
            return (String*)0;
        String* s = String.withCString("[rbp-");
        s.appendFormat("%lu]", slotOf(v));
        return s;
        }

    static IROperand* phiSourceFrom(IRInsn* phi, IRBlock* from)
        {
        for (u32 i = (u32)0; i + (u32)1 < phi.ops().count(); i = i + (u32)2)
            {
            IROperand* b = (IROperand*)phi.ops().get(i);
            if (b.kind() == (u8)OPK_BLOCK && b.blk() == from)
                return (IROperand*)phi.ops().get(i + (u32)1);
            }
        return (IROperand*)0;
        }

    // ── Operand access ───────────────────────────────────────────────────
    //
    // Three shapes, because x86 cares which one you use: a plain load at the
    // value's natural width, a ZERO-extended load (addresses and indices need
    // the whole 64-bit register clean), and a SIGN-aware index load.
    void load(IROperand* op, u8 base)
        {
        if (op.kind() == (u8)OPK_IMMI)
            {
            _out.appendFormat("\tmov\t%s, %s\n", reg(base, (u32)8).cString(), immText(op).cString());
            return;
            }
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            {
            _out.appendFormat("\txor\t%s, %s\n", reg(base, (u32)8).cString(), reg(base, (u32)8).cString());
            return;
            }
        IRValue* v = op.val();
        u32 w = widthOfValue(v);
        String* home = homeOf(v);
        if (home != (String*)0)
            {
            movFromHome(home, w, reg(base, w));
            return;
            }
        if (!hasSlot(v))
            {
            _out.appendFormat("\txor\t%s, %s\n", reg(base, (u32)8).cString(), reg(base, (u32)8).cString());
            return;
            }
        // A sub-8 mov leaves the high bits as they were, so the natural-width
        // view is used and any caller needing more extends explicitly.
        _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", reg(base, w).cString(), slotOf(v));
        }

    void loadZX(IROperand* op, u8 base)
        {
        String* r32 = reg(base, (u32)4);
        String* r64 = reg(base, (u32)8);
        if (op.kind() == (u8)OPK_IMMI)
            {
            _out.appendFormat("\tmov\t%s, %s\n", r64.cString(), immText(op).cString());
            return;
            }
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            {
            _out.appendFormat("\txor\t%s, %s\n", r64.cString(), r64.cString());
            return;
            }
        IRValue* v = op.val();
        u32 w = widthOfValue(v);
        String* home = homeOf(v);
        if (home != (String*)0)
            {
            if (w >= (u32)8)
                movFromHome(home, (u32)8, r64);
            else if (w == (u32)4)
                movFromHome(home, (u32)4, r32);
            else
                _out.appendFormat("\tmovzx\t%s, %s\n", r32.cString(), regView(home, w).cString());
            return;
            }
        if (!hasSlot(v))
            {
            _out.appendFormat("\txor\t%s, %s\n", r64.cString(), r64.cString());
            return;
            }
        u32 sl = slotOf(v);
        if (w >= (u32)8)
            _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", r64.cString(), sl);
        else if (w == (u32)4)
            _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", r32.cString(), sl); // zero-extends
        else
            _out.appendFormat("\tmovzx\t%s, %s [rbp-%lu]\n", r32.cString(),
                              sizeKw(w).cString(), sl);
        }

    // An element index extends to 64 bits by its OWN signedness. `u16@ p =
    // &a[3]; @(p - (i16)2) = v;` lowers to a signed 16-bit index of −2;
    // zero-extending it made that 65534 and the store landed 128 KB past the
    // array. arm64 got this right, so it only ever showed on x86-64.
    void loadIndex(IROperand* op, u8 base)
        {
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            {
            loadZX(op, base);
            return;
            }
        IRValue* v = op.val();
        u32 w = fieldWidth(v.ty());
        if (w == (u32)0 || w >= (u32)8 || !isSignedTy(v.ty()))
            {
            loadZX(op, base);
            return;
            }
        String* r64 = reg(base, (u32)8);
        String* home = homeOf(v);
        // 32-to-64 is spelled movsxd, a DISTINCT opcode. Getting it wrong is not
        // a syntax nit: `movsx r64, r32` assembles as a sign-extend from a BYTE
        // on anything that accepts it, and clang rejects it outright.
        if (home != (String*)0)
            {
            _out.appendFormat("\t%s\t%s, %s\n", w == (u32)4 ? "movsxd" : "movsx",
                              r64.cString(), regView(home, w).cString());
            return;
            }
        if (!hasSlot(v))
            {
            _out.appendFormat("\txor\t%s, %s\n", r64.cString(), r64.cString());
            return;
            }
        u32 sl = slotOf(v);
        if (w == (u32)4)
            _out.appendFormat("\tmovsxd\t%s, dword ptr [rbp-%lu]\n", r64.cString(), sl);
        else
            _out.appendFormat("\tmovsx\t%s, %s [rbp-%lu]\n", r64.cString(),
                              sizeKw(w).cString(), sl);
        }

    // An operand extended (sign or zero) to a COMPARE width, so a cmp never
    // sees stale high bits from a narrow load.
    void loadExt(IROperand* op, u8 base, bool sgn, u32 w)
        {
        String* rw = reg(base, w);
        if (op.kind() == (u8)OPK_IMMI)
            {
            _out.appendFormat("\tmov\t%s, %s\n", rw.cString(), immText(op).cString());
            return;
            }
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            {
            _out.appendFormat("\txor\t%s, %s\n", rw.cString(), rw.cString());
            return;
            }
        IRValue* v = op.val();
        u32 nat = widthOfValue(v);
        String* home = homeOf(v);
        // 32->64 has its own spellings and NEITHER is movsx/movzx: signed is
        // `movsxd` (a distinct opcode), unsigned is a plain 32-bit `mov`,
        // because writing a 32-bit register zero-extends into the full 64.
        // The assembler rejects `movsx rax, ebx` outright — it only became
        // reachable once a 32-bit value could widen to i64.
        bool w32to64 = (nat == (u32)4 && w == (u32)8);
        if (home != (String*)0)
            {
            if (nat >= w)
                movFromHome(home, w, rw);
            else if (w32to64)
                _out.appendFormat("\t%s\t%s, %s\n", sgn ? "movsxd" : "mov",
                                  sgn ? rw.cString() : reg(base, (u32)4).cString(),
                                  regView(home, (u32)4).cString());
            else
                _out.appendFormat("\t%s\t%s, %s\n", sgn ? "movsx" : "movzx",
                                  rw.cString(), regView(home, nat).cString());
            return;
            }
        if (!hasSlot(v))
            {
            _out.appendFormat("\txor\t%s, %s\n", rw.cString(), rw.cString());
            return;
            }
        u32 sl = slotOf(v);
        if (nat >= w)
            _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", rw.cString(), sl);
        else if (w32to64)
            _out.appendFormat("\t%s\t%s, dword ptr [rbp-%lu]\n", sgn ? "movsxd" : "mov",
                              sgn ? rw.cString() : reg(base, (u32)4).cString(), sl);
        else
            _out.appendFormat("\t%s\t%s, %s [rbp-%lu]\n", sgn ? "movsx" : "movzx",
                              rw.cString(), sizeKw(nat).cString(), sl);
        }

    // A homed result lives in its register; an unhomed one goes to its slot at
    // its own width.
    void store(u8 base, IRValue* res)
        {
        if (res == (IRValue*)0)
            return;
        u32 w = widthOfValue(res);
        String* home = homeOf(res);
        if (home != (String*)0)
            {
            movIntoHome(home, w, reg(base, w));
            return;
            }
        if (!hasSlot(res))
            return;
        _out.appendFormat("\tmov\t[rbp-%lu], %s\n", slotOf(res), reg(base, w).cString());
        }

    // An immediate's TEXT, at the payload's full 64 bits. The reference prints
    // `%lld` from an int64_t; appendFormat understands one `l`, so this goes
    // through String.withI64 / withU64 instead of a format specifier. The
    // unsigned flag still decides the spelling, because a value with the top
    // bit set is a magnitude on one path and a negative number on the other.
    static String* immText(IROperand* op)
        {
        if (op.uimm() && op.imm() < (i64)0)
            return String.withU64((u64)op.imm());
        return String.withI64(op.imm());
        }

    // An operand as an x86 SOURCE at width w, usable as the second operand of a
    // two-address op writing `resR`: an immediate, a home register view, or slot
    // memory. If it currently lives in resR — where producing the result would
    // clobber it — it is copied to rcx first.
    String* srcOperand(IROperand* op, u32 w, String* resR)
        {
        if (op.kind() == (u8)OPK_IMMI)
            {
            // In 64-bit mode EVERY arithmetic/logical immediate is an imm32,
            // SIGN-EXTENDED — there is no `and r64, imm64`, nor or/xor/add/sub.
            // Handing one a wider constant loses its top 32 bits: `x &
            // 0xFF00FF00FF` assembled as `x & 0x00FF00FF` and every 64-bit AND
            // came back with a zero high word (bug 089). The imul path above
            // already guards this and its comment claimed the general path
            // staged wide constants in a register — it did not, until here.
            //
            // rcx is the scratch everywhere else in this method, so it is only
            // wrong when rcx IS the destination; rax is free in that case,
            // because this path touches nothing but the result and one scratch.
            if (w == (u32)8 && (op.imm() > (i64)2147483647 || op.imm() < (i64)0 - (i64)2147483648))
                {
                u8 sc = resR.equals(reg((u8)'c', w)) ? (u8)'a' : (u8)'c';
                _out.appendFormat("\tmov\t%s, %s\n", reg(sc, w).cString(),
                                  immText(op).cString());
                return reg(sc, w);
                }
            return immText(op);
            }
        if (op.kind() == (u8)OPK_USE && op.val() != (IRValue*)0)
            {
            String* home = homeOf(op.val());
            if (home != (String*)0)
                {
                String* hv = regView(home, w);
                if (hv.equals(resR))
                    {
                    _out.appendFormat("\tmov\t%s, %s\n", reg((u8)'c', w).cString(), hv.cString());
                    return reg((u8)'c', w);
                    }
                return hv;
                }
            if (hasSlot(op.val()))
                {
                String* o = String.withCString("[rbp-");
                o.appendFormat("%lu]", slotOf(op.val()));
                return o;
                }
            }
        _out.appendFormat("\tmov\t%s, 0\n", reg((u8)'c', w).cString());
        return reg((u8)'c', w);
        }

    // -g: the line the last `.loc` named (file -1 = none yet, this function).
    bool _lastDbg;
    u32 _lastDbgFile;
    u32 _lastDbgLine;

    // -g: a `.loc` before the first instruction of each new source line, for
    // the assembler's line table.
    void emitLoc(IRInsn* n)
        {
        if (!n.hasDbg())
            return;
        if (_lastDbg && n.dbgLine() == _lastDbgLine && n.dbgFile() == _lastDbgFile)
            return;
        _out.appendFormat("\t.loc\t%lu %lu %lu\n", n.dbgFile() + (u32)1, n.dbgLine(), n.dbgCol());
        _lastDbg = true;
        _lastDbgFile = n.dbgFile();
        _lastDbgLine = n.dbgLine();
        }

    // ── C++ exception handlers (C/C++ input, option (a) phase 2) ─────────
    // As the arm64 back end: each Invoke's call between two labels, its pad
    // and action; the function's call-site, action and type tables as
    // .xc_lsda directives, which the assembler turns into the LSDA. A filter
    // (a dynamic exception specification, #983) is a list in the
    // exception-spec table, its record's value -(1 + the list's offset).
    Array* _ehSites;
    Array* _ehTypes;
    Map* _ehPadAction;
    String* _ehActions;
    String* _ehSpecs;
    u32 _ehN;

    static void ulebHexInto(String* hex, u32 v)
        {
        while (true)
            {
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

    static void slebInto(String* hex, i64 v)
        {
        bool more = true;
        while (more)
            {
            u32 b = (u32)(v & (i64)$7F);
            v = v >> (i64)7;
            if ((v == (i64)0 && (b & (u32)$40) == (u32)0) || (v == (i64)-1 && (b & (u32)$40) != (u32)0)) more = false;
            else b = b | (u32)$80;
            hex.appendFormat("%02x", b);
            }
        }

    void ehPrepare(IRFunc* fn)
        {
        _ehSites = new Array();
        _ehTypes = new Array();
        _ehPadAction = new Map();
        _ehActions = new String();
        _ehSpecs = new String();
        _ehN = (u32)0;
        u32 bytes = (u32)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            IRInsn* lp = (IRInsn*)0;
            for (u32 k = (u32)0; k < bb.insns().count() && lp == (IRInsn*)0; k = k + (u32)1)
                if (((IRInsn*)bb.insns().get(k)).isOp(opLandingPad))
                    lp = (IRInsn*)bb.insns().get(k);
            if (lp == (IRInsn*)0)
                continue;
            Array* filters = new Array();
            u32 q = (u32)0;
            bool cleanup = false;
            while (q < lp.ops().count())
                {
                i64 kind = ((IROperand*)lp.ops().get(q)).imm();
                q = q + (u32)1;
                if (kind == (i64)2) { cleanup = true; continue; }
                if (q >= lp.ops().count()) break;
                if (kind == (i64)1)
                    {
                    // filter: the count, then its typeinfos.
                    u32 nt = (u32)((IROperand*)lp.ops().get(q)).imm();
                    q = q + (u32)1;
                    u32 off = _ehSpecs.byteLength() / (u32)2;
                    for (u32 j = (u32)0; j < nt && q < lp.ops().count(); j = j + (u32)1)
                        {
                        X86_64.ulebHexInto(_ehSpecs, ehTypeIndex((IROperand*)lp.ops().get(q)));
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
            if (cleanup) filters.add((Object*)Number.with((i64)0));
            if (filters.count() == (u32)0) { _ehPadAction.set((Hashable*)bb.name(), (Object*)Number.with((u32)0)); continue; }
            _ehPadAction.set((Hashable*)bb.name(), (Object*)Number.with(bytes + (u32)1));
            for (u32 r = (u32)0; r < filters.count(); r = r + (u32)1)
                {
                String* rec = new String();
                X86_64.slebInto(rec, ((Number*)filters.get(r)).asI64());
                X86_64.slebInto(rec, r + (u32)1 < filters.count() ? (i64)1 : (i64)0);
                _ehActions.append(rec);
                bytes = bytes + rec.byteLength() / (u32)2;
                }
            }
        }

    void emitInvoke(IRFunc* fn, IRBlock* bb, IRInsn* t)
        {
        u32 nops = t.ops().count();
        if (nops < (u32)4)
            return;
        IROperand* normal = (IROperand*)t.ops().get(nops - (u32)2);
        IROperand* unwind = (IROperand*)t.ops().get(nops - (u32)1);
        if (normal.kind() != (u8)OPK_BLOCK || unwind.kind() != (u8)OPK_BLOCK)
            return;
        _ehN = _ehN + (u32)1;
        String* lb = String.withFormat(".Lxceh_%s_%ub", safeSym(fn.name()).cString(), _ehN);
        String* le = String.withFormat(".Lxceh_%s_%ue", safeSym(fn.name()).cString(), _ehN);
        _out.appendFormat("%s:\n", lb.cString());
        // The arguments end before the memory token and the two blocks. On
        // win64 the frame keeps rsp fixed after the prologue, so the pad
        // starts with the rsp the unwinder restores.
        bool indirect = ((IROperand*)t.ops().get((u32)0)).kind() != (u8)OPK_SYM;
        if (_win64)
            emitWin64Call(fn, t, indirect, nops - (u32)3);
        else
            emitSysVCall(fn, t, indirect, nops - (u32)3);
        _out.appendFormat("%s:\n", le.cString());
        Object* act = _ehPadAction != (Map*)0 ? _ehPadAction.get((Hashable*)unwind.blk().name()) : (Object*)0;
        _ehSites.add((Object*)lb);
        _ehSites.add((Object*)le);
        _ehSites.add((Object*)blockLabel(fn, unwind.blk()));
        _ehSites.add((Object*)Number.with(act != (Object*)0 ? ((Number*)act).asU32() : (u32)0));
        phiEdges(fn, bb, normal.blk());
        _out.appendFormat("\tjmp\t%s\n", blockLabel(fn, normal.blk()).cString());
        }

    void ehFinish(IRFunc* fn)
        {
        if (_ehSites == (Array*)0 || _ehSites.count() == (u32)0)
            return;
        String* nm = safeSym(fn.name());
        _out.appendFormat(".Lxceh_%s_end:\n", nm.cString());
        _out.appendFormat("\t.xc_lsda_begin %s .Lxceh_%s_end\n", nm.cString(), nm.cString());
        for (u32 i = (u32)0; i + (u32)3 < _ehSites.count(); i = i + (u32)4)
            _out.appendFormat("\t.xc_lsda_cs %s %s %s %lu\n", ((String*)_ehSites.get(i)).cString(),
                              ((String*)_ehSites.get(i + (u32)1)).cString(), ((String*)_ehSites.get(i + (u32)2)).cString(),
                              ((Number*)_ehSites.get(i + (u32)3)).asU32());
        if (_ehActions.byteLength() > (u32)0)
            _out.appendFormat("\t.xc_lsda_actions %s\n", _ehActions.cString());
        if (_ehSpecs != (String*)0 && _ehSpecs.byteLength() > (u32)0)
            _out.appendFormat("\t.xc_lsda_specs %s\n", _ehSpecs.cString());
        for (u32 i = (u32)0; i < _ehTypes.count(); i = i + (u32)1)
            _out.appendFormat("\t.xc_lsda_type %s\n", ((String*)_ehTypes.get(i)).cString());
        _out.appendCString("\t.xc_lsda_end\n");
        _ehSites = (Array*)0;
        }

    String* blockLabel(IRFunc* fn, IRBlock* bb)
        {
        String* s = String.withCString(".L_");
        s.append(fn.name());
        s.appendCString("_");
        s.append(bb.name());
        return s;
        }

    void emitBlock(IRFunc* fn, IRBlock* bb, bool loopHead)
        {
        // Align loop heads. x86 fetches in 16-byte windows, so a hot loop whose
        // head straddles one costs throughput every iteration — and whether it
        // straddles is decided by however much code happens to precede it.
        // Regenerating the RUNTIME (which branch_mix never calls in its loop)
        // moved that benchmark 57ms -> 79ms, a 37% swing from pure layout.
        // THIRTY-TWO, and only because the ELF writer now puts .text on a
        // 64-byte boundary. The assembler pads relative to the START of the
        // section, so a section-relative 32-byte boundary is an absolute one
        // only when the section itself is at least that aligned; at the old
        // align-16 base every head landed at 16 mod 32, in the middle of a
        // fetch window, which is worse than the arbitrary phase align-4 gives.
        // Both halves together, measured on the x86-64 host over all nineteen
        // benchmarks: mem_copy -27%, sort_small -18%, branch_mix +12%, the
        // rest within 2%; 1.9% faster on the geometric mean. The point is as
        // much that the phase is now DETERMINISTIC — it no longer re-rolls
        // when unrelated code ahead of a hot function changes size, which had
        // produced 37% swings between byte-identical loops. private:docs/bugs/232.
        // SIXTY-FOUR since the 0.85 re-issue: at 32 a head's phase within a
        // 64-byte line still re-rolled with the code ahead of it, and on a
        // Zen 5 host the re-issue's own changes moved sort_small 0.93 -> 1.43 s,
        // mem_copy 0.34 -> 0.46 and sieve 1.01 -> 1.11 with byte-identical
        // loops; at 64 they are back (best of seven, every benchmark within
        // 5%, none slower beyond that). The ELF writer's 64-byte .text makes
        // it absolute.
        if (loopHead)
            _out.appendCString("\t.p2align\t6, 0x90\n");
        _out.appendFormat("%s:\n", blockLabel(fn, bb).cString());
        for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
            {
            emitLoc((IRInsn*)bb.insns().get(i));
            if (i + (u32)1 < bb.insns().count()
                && selPair((IRInsn*)bb.insns().get(i), (IRInsn*)bb.insns().get(i + (u32)1)))
                {
                emitSelectPair((IRInsn*)bb.insns().get(i), (IRInsn*)bb.insns().get(i + (u32)1));
                i = i + (u32)1;
                continue;
                }
            if (i + (u32)1 < bb.insns().count()
                && fmaPair((IRInsn*)bb.insns().get(i), (IRInsn*)bb.insns().get(i + (u32)1)))
                {
                emitFmaPair((IRInsn*)bb.insns().get(i), (IRInsn*)bb.insns().get(i + (u32)1));
                i = i + (u32)1;
                continue;
                }
            if (i + (u32)1 < bb.insns().count()
                && vfmaPair((IRInsn*)bb.insns().get(i), (IRInsn*)bb.insns().get(i + (u32)1)))
                {
                emitVfmaPair((IRInsn*)bb.insns().get(i), (IRInsn*)bb.insns().get(i + (u32)1));
                i = i + (u32)1;
                continue;
                }
            emitInsn(fn, bb, (IRInsn*)bb.insns().get(i));
            }
        if (bb.term() != (IRInsn*)0)
            {
            emitLoc(bb.term());
            emitTerminator(fn, bb, bb.term());
            }
        else
            emitEpilogue();
        }

    void emitInsn(IRFunc* fn, IRBlock* bb, IRInsn* n)
        {
        if ((_vRemat == (Map*)0 || _vRemat.count() == (u32)0) && (_vSpill == (Map*)0 || _vSpill.count() == (u32)0))
            {
            emitInsn1(fn, bb, n);
            return;
            }
        // A constant splat the vector allocator gave no register is made where
        // it is read; a spilled value is reloaded from its slot where it is
        // read, into xmm15, xmm14, xmm13 (ymm/zmm by its width), and a spilled
        // result written in xmm12 and stored after. A folded value is read from
        // memory by its consumer already.
        if (n.res() != (IRValue*)0 && inMap(_vRemat, n.res()))
            return;
        Array* made = new Array();
        u32 scratch = (u32)15;
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0 || made.contains((Object*)o.val()))
                continue;
            bool re = inMap(_vRemat, o.val());
            if (!re && !(inMap(_vSpill, o.val()) && !isFolded(o.val())))
                continue;
            // Three operands at most, in xmm15-xmm13: below that the scratch
            // would meet the spilled result's xmm12 and then the allocator's
            // own pool. No vector instruction reads more than three vectors.
            if (scratch < (u32)13)
                {
                Stdio.printf("xcc-cg-x86_64: error: vector register pressure "
                             "exceeded the 14-register SSE pool in '%s'\n",
                             fn.name().cString());
                Process.exit((i32)1);
                }
            String* name = vecScratchName(o.val(), scratch);
            scratch = scratch - (u32)1;
            _vec.set((Hashable*)o.val(), (Object*)name);
            if (re)
                {
                IRInsn* sp = IRInsn.with(String.withCString("VSplat"));
                sp.setRes(o.val());
                sp.add((IROperand*)_vRemat.get((Hashable*)o.val()));
                emitVSplat(sp);
                }
            else
                vecSlotMove(o.val(), name, true);
            made.add((Object*)o.val());
            }
        bool store = n.res() != (IRValue*)0 && inMap(_vSpill, n.res()) && !isFolded(n.res());
        String* rn = (String*)0;
        if (store)
            {
            rn = vecScratchName(n.res(), (u32)12);
            _vec.set((Hashable*)n.res(), (Object*)rn);
            }
        emitInsn1(fn, bb, n);
        if (store)
            {
            vecSlotMove(n.res(), rn, false);
            _vec.remove((Hashable*)n.res());
            }
        for (u32 k = (u32)0; k < made.count(); k = k + (u32)1)
            _vec.remove((Hashable*)made.get(k));
        }

    // xmmN, ymmN or zmmN for v's width.
    String* vecScratchName(IRValue* v, u32 r)
        {
        String* name = String.withCString(isWide512VecTy(v.ty()) ? "zmm" : (isWideVecTy(v.ty()) ? "ymm" : "xmm"));
        name.appendFormat("%lu", r);
        return name;
        }

    // A spilled vector between its frame slot and the register `reg`.
    void vecSlotMove(IRValue* v, String* reg, bool load)
        {
        Object* home = _vSpillAlias == (Map*)0 ? (Object*)0 : _vSpillAlias.get((Hashable*)v);
        u32 off = slotOf(home == (Object*)0 ? v : (IRValue*)home);
        if (isWide512VecTy(v.ty()))
            {
            if (load)
                _out.appendFormat("\tvmovdqu32\t%s, zmmword ptr [rbp-%lu]\n", reg.cString(), off);
            else
                _out.appendFormat("\tvmovdqu32\tzmmword ptr [rbp-%lu], %s\n", off, reg.cString());
            }
        else if (isWideVecTy(v.ty()))
            {
            if (load)
                _out.appendFormat("\tvmovdqu\t%s, ymmword ptr [rbp-%lu]\n", reg.cString(), off);
            else
                _out.appendFormat("\tvmovdqu\tymmword ptr [rbp-%lu], %s\n", off, reg.cString());
            }
        else if (load)
            _out.appendFormat("\tmovdqu\t%s, xmmword ptr [rbp-%lu]\n", reg.cString(), off);
        else
            _out.appendFormat("\tmovdqu\txmmword ptr [rbp-%lu], %s\n", off, reg.cString());
        }

    void emitInsn1(IRFunc* fn, IRBlock* bb, IRInsn* n)
        {
        // The dispatch is split for the frame budget alone: one chain of string
        // comparisons builds more temporaries than a 16 KB frame holds.
        u16 op = n.opc();
        if (op == opPhi)
            return; // edge copies
        // An And whose one use is a Select-fused `== 0`: the Select tests its
        // operand against the mask itself (see _selSkip).
        if (n.res() != (IRValue*)0 && op == opAnd && inSelSkip(n.res()))
            return;
        // A Select's true value, made after the Select's branch (see _selSink).
        if (n.res() != (IRValue*)0 && inSelSkip(n.res())
            && (op == opFAdd || op == opFSub
                || op == opFMul || op == opFDiv))
            return;
        if (dispatchCore(n, op))
            return;
        if (dispatchMemory(fn, n, op))
            return;
        if (dispatchRuntime(fn, n, op))
            return;
        if (dispatchFloat(n, op))
            return;
        if (dispatchVector(n, op))
            return;
        unsupported(n.op());
        }

    bool dispatchCore(IRInsn* n, u16 op)
        {
        if (op == opConst)
            {
            emitConst(n);
            return true;
            }
        if (op == opZExt)
            {
            if (n.res() != (IRValue*)0 && _zxIdx != (Map*)0 && _zxIdx.get((Hashable*)n.res()) != (Object*)0)
                return true;
            emitZExt(n);
            return true;
            }
        if (op == opSExt)
            {
            emitSExt(n);
            return true;
            }
        if (op == opTrunc || op == opCopy || op == opBitcast)
            {
            emitPlainCast(n);
            return true;
            }
        if (op == opIntToPtr)
            {
            emitIntToPtr(n);
            return true;
            }
        if (op == opPtrToInt)
            {
            emitReinterpret(n);
            return true;
            }
        String* mn = intBinOpMnemonic(op);
        if (mn != (String*)0)
            {
            emitBinary(n, mn);
            return true;
            }
        if (op == opShl || op == opLShr || op == opAShr)
            {
            emitShift(n);
            return true;
            }
        if (op == opNeg || op == opNot)
            {
            emitUnary(n);
            return true;
            }
        if (op == opUDiv || op == opURem || op == opSDiv || op == opSRem)
            {
            emitDivRem(n);
            return true;
            }
        if (op == opICmp)
            {
            emitICmp(n);
            return true;
            }
        if (op == opSelect)
            {
            emitSelect(n);
            return true;
            }
        return false;
        }

    bool dispatchMemory(IRFunc* fn, IRInsn* n, u16 op)
        {
        if (op == opAddrOf)
            {
            emitAddrOf(n);
            return true;
            }
        if (op == opElementAddr)
            {
            emitElementAddr(n);
            return true;
            }
        if (op == opFieldAddr)
            {
            emitFieldAddr(n);
            return true;
            }
        // C++ handlers: the personality hands the pad the exception in rax
        // and the selector in edx (SysV and win64 alike).
        if (op == opLandingPad)
            {
            store((u8)'a', n.res());
            return true;
            }
        if (op == opEhSelector)
            {
            store((u8)'d', n.res());
            return true;
            }
        if (op == opEhTypeId)
            {
            IROperand* tt = n.ops().count() > (u32)0 ? (IROperand*)n.ops().get((u32)0) : (IROperand*)0;
            u32 idx = (u32)0;
            for (u32 i = (u32)0; tt != (IROperand*)0 && _ehTypes != (Array*)0 && i < _ehTypes.count(); i = i + (u32)1)
                if (((String*)_ehTypes.get(i)).equals(tt.name())) idx = i + (u32)1;
            _out.appendFormat("\tmov\teax, %lu\n", idx);
            store((u8)'a', n.res());
            return true;
            }
        // A volatile access is the plain one, one instruction, as written
        // (#901): no fold, fusion or merge matches it, since each of those
        // looks for a Load or a Store by name.
        if (op == opLoad || op == opLoadVolatile)
            {
            emitLoad(n);
            return true;
            }
        if (op == opStore || op == opStoreVolatile)
            {
            emitStore(n);
            return true;
            }
        if (op == opCall || op == opCallBanked || op == opCallCloaked)
            {
            emitCall(fn, n, false);
            return true;
            }
        if (op == opCallIndirect || op == opCallBankedIndirect)
            {
            emitCall(fn, n, true);
            return true;
            }
        if (op == opAtomicRMW || op == opCmpXchg || op == opAtomicLoad || op == opAtomicStore || op == opFence)
            {
            // Bracketed as an asm body is, out of the text peepholes' sight:
            // cmpxchg reads and writes rax unnamed, and xadd and xchg write
            // their register operand.
            _out.appendCString("\t# inline asm\n");
            emitAtomic(n, op);
            _out.appendCString("\t# end inline asm\n");
            return true;
            }
        if (op == opMemCopy)
            {
            emitMemHelper(n, String.withCString("memcpy"));
            return true;
            }
        if (op == opMemSet)
            {
            emitMemHelper(n, String.withCString("memset"));
            return true;
            }
        return false;
        }

    bool dispatchRuntime(IRFunc* fn, IRInsn* n, u16 op)
        {
        if (op == opRetain)
            {
            emitRetain(n);
            return true;
            }
        if (op == opRelease || op == opAutorelease)
            {
            emitRelease(n);
            return true;
            }
        if (op == opWeakRegister)
            {
            emitWeakRegister(n);
            return true;
            }
        if (op == opWeakUnregister)
            {
            emitWeakOne(n, String.withCString("_xtc_weak_unregister"), false);
            return true;
            }
        if (op == opWeakLoad)
            {
            emitWeakOne(n, String.withCString("_xtc_weak_load"), true);
            return true;
            }
        if (op == opAggBuild)
            {
            emitAggBuild(n);
            return true;
            }
        if (op == opAggExtract)
            {
            emitAggExtract(n);
            return true;
            }
        if (op == opVTblDispatch)
            {
            emitVTblDispatch(fn, n);
            return true;
            }
        if (op == opProtoDispatch)
            {
            emitProtoDispatchX86(fn, n);
            return true;
            }
        if (op == opVTblLoad)
            {
            emitVTblLoad(n);
            return true;
            }
        if (op == opProtoLoad)
            {
            emitProtoLoadX86(n);
            return true;
            }
        if (op == opAsm)
            {
            emitAsm(n);
            return true;
            }
        // The optimiser's unreachable marker: control provably never gets here.
        if (op == opUnreachable)
            return true;
        return false;
        }

    bool dispatchFloat(IRInsn* n, u16 op)
        {
        if (op == opFAdd || op == opFSub || op == opFMul || op == opFDiv)
            {
            emitFBin(n);
            return true;
            }
        if (op == opFNeg)
            {
            emitFNeg(n);
            return true;
            }
        if (op == opFSqrt)
            {
            emitFSqrt(n);
            return true;
            }
        if (op == opSIToFp || op == opUIToFp)
            {
            emitIntToFp(n);
            return true;
            }
        if (op == opFpToSI || op == opFpToUI)
            {
            emitFpToInt(n);
            return true;
            }
        if (op == opFpExt)
            {
            emitFpConvert(n, true);
            return true;
            }
        if (op == opFpTrunc)
            {
            emitFpConvert(n, false);
            return true;
            }
        if (op == opFCmp)
            {
            emitFCmp(n);
            return true;
            }
        return false;
        }

    bool dispatchVector(IRInsn* n, u16 op)
        {
        if (op == opVLoad)
            {
            emitVLoad(n);
            return true;
            }
        if (op == opVStore)
            {
            emitVStore(n);
            return true;
            }
        if (op == opVSplat)
            {
            emitVSplat(n);
            return true;
            }
        if (op == opVAdd || op == opVSub || op == opVMul || op == opVDiv || op == opVAnd || op == opVOr || op == opVXor || op == opVMax || op == opVMin)
            {
            emitVBin(n);
            return true;
            }
        if (op == opVSqrt)
            {
            emitVSqrt(n);
            return true;
            }
        if (op == opVMulHi)
            {
            emitVMulHi(n);
            return true;
            }
        if (op == opVLShr)
            {
            emitVLShr(n);
            return true;
            }
        if (op == opVShl)
            {
            emitVShl(n);
            return true;
            }
        if (op == opVNot)
            {
            emitVNot(n);
            return true;
            }
        if (op == opVReduceAdd)
            {
            emitVReduceAdd(n);
            return true;
            }
        if (op == opVReduceMax || op == opVReduceMin)
            {
            emitVReduceMinMax(n);
            return true;
            }
        if (op == opVICmp)
            {
            emitVICmp(n);
            return true;
            }
        if (op == opVFCmp)
            {
            emitVFCmp(n);
            return true;
            }
        if (op == opVRotl)
            {
            emitVRotl(n);
            return true;
            }
        if (op == opVBsl)
            {
            emitVBsl(n);
            return true;
            }
        if (op == opVSIToFp)
            {
            emitVSIToFp(n);
            return true;
            }
        if (op == opVFpToSI)
            {
            emitVFpToSI(n);
            return true;
            }
        if (op == opVFpExt || op == opVFpTrunc || op == opVWiden || op == opVNarrow)
            {
            emitVHalfConv(n);
            return true;
            }
        if (op == opVAddLP)
            {
            emitVAddLP(n);
            return true;
            }
        return false;
        }

    static String* intBinOpMnemonic(u16 op)
        {
        if (op == opAdd)
            return String.withCString("add");
        if (op == opSub)
            return String.withCString("sub");
        if (op == opMul)
            return String.withCString("imul");
        if (op == opAnd)
            return String.withCString("and");
        if (op == opOr)
            return String.withCString("or");
        if (op == opXor)
            return String.withCString("xor");
        return (String*)0;
        }

    void emitConst(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        IROperand* k = (IROperand*)n.ops().get((u32)0);
        // A HOMED float constant has to reach its HOME. This used to write the
        // raw bits into the slot and stop — "the slot is read back with
        // movss/movsd", which stopped being true when floats got registers.
        // float_math's `double acc = 0.0` then started at whatever the seeding
        // loop had left in that xmm, and came out exactly 1 too high.
        String* chome = homeOf(n.res());
        if (CgCommon.isFloatTy(n.res().ty()) && k.kind() == (u8)OPK_IMMF && isXmmHome(chome))
            {
            String* h2 = k.fpHex();
            if (IRType.is(n.res().ty(), tyF64))
                {
                _out.appendFormat("\tmovabs\trax, %s\n", decOfHex64(h2).cString());
                _out.appendFormat("\tmovq\t%s, rax\n", chome.cString());
                }
            else
                {
                _out.appendFormat("\tmov\teax, %lu\n", f32BitsOfHex(h2));
                _out.appendFormat("\tmovd\t%s, eax\n", chome.cString());
                }
            return;
            }
        if (CgCommon.isFloatTy(n.res().ty()) && k.kind() == (u8)OPK_IMMF && hasSlot(n.res()))
            {
            // The immediate carries the raw IEEE DOUBLE bits; the slot is read
            // back with movss/movsd, so the pattern goes straight in. An F32
            // narrows first.
            String* hex = k.fpHex();
            if (IRType.is(n.res().ty(), tyF64))
                {
                _out.appendFormat("\tmovabs\trax, %s\n", decOfHex64(hex).cString());
                _out.appendFormat("\tmov\t[rbp-%lu], rax\n", slotOf(n.res()));
                }
            else
                {
                _out.appendFormat("\tmov\tdword ptr [rbp-%lu], %lu\n",
                                  slotOf(n.res()), f32BitsOfHex(hex));
                }
            return;
            }
        load(k, (u8)'a');
        store((u8)'a', n.res());
        }

    // A 16-hex-digit pattern as an unsigned DECIMAL, which is how `movabs`
    // spells it. There is no 64-bit integer here, so the digits are produced by
    // long division on the two halves.
    static String* decOfHex64(String* hex)
        {
        Array* digits = new Array();
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            digits.add((Object*)Number.withU32(hexDigit(hex, i)));
        String* outDigits = String.withCString("");
        bool any = false;
        // Repeated division by 10 over the base-16 digit string.
        while (true)
            {
            u32 rem = (u32)0;
            bool nonZero = false;
            for (u32 i = (u32)0; i < digits.count(); i = i + (u32)1)
                {
                u32 cur = rem * (u32)16 + ((Number*)digits.get(i)).asU32();
                u32 q = cur / (u32)10;
                rem = cur % (u32)10;
                digits.set(i, (Object*)Number.withU32(q));
                if (q != (u32)0)
                    nonZero = true;
                }
            String* d = String.withCString("");
            d.appendFormat("%lu", rem);
            d.append(outDigits);
            outDigits = d;
            any = true;
            if (!nonZero)
                break;
            }
        return any ? outDigits : String.withCString("0");
        }

    static u32 hexDigit(String* hex, u32 i)
        {
        if (i >= hex.byteLength())
            return (u32)0;
        u8 c = hex.byteAt(i);
        if (c >= (u8)'0' && c <= (u8)'9')
            return (u32)(c - (u8)'0');
        if (c >= (u8)'a' && c <= (u8)'f')
            return (u32)(c - (u8)'a') + (u32)10;
        if (c >= (u8)'A' && c <= (u8)'F')
            return (u32)(c - (u8)'A') + (u32)10;
        return (u32)0;
        }

    static u32 f32BitsOfHex(String* hex)
        {
        Array* le = new Array();
        for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
            {
            u32 idx = ((u32)7 - i) * (u32)2;
            le.add((Object*)Number.withU32(hexDigit(hex, idx) * (u32)16 + hexDigit(hex, idx + (u32)1)));
            }
        return f32BitsOfLE(le);
        }

    void emitZExt(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        // A 32-bit value from one GPR home to another: a 32-bit mov clears the
        // upper half by itself (not `mov eax, src; mov dst, rax`, which every
        // u32 array index paid).
        IROperand* s = (IROperand*)n.ops().get((u32)0);
        String* rh = homeOf(n.res());
        if (rh != (String*)0 && !isXmmHome(rh) && s.kind() == (u8)OPK_USE && s.val() != (IRValue*)0
            && widthOfValue(s.val()) == (u32)4)
            {
            String* sh = homeOf(s.val());
            if (sh != (String*)0 && !isXmmHome(sh))
                {
                _out.appendFormat("\tmov\t%s, %s\n", regView(rh, (u32)4).cString(), regView(sh, (u32)4).cString());
                return;
                }
            }
        loadZX(s, (u8)'a');
        store((u8)'a', n.res());
        }

    void emitSExt(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        u32 dw = widthOfValue(n.res());
        loadExt((IROperand*)n.ops().get((u32)0), (u8)'a', true, dw < (u32)4 ? (u32)4 : dw);
        store((u8)'a', n.res());
        }

    void emitPlainCast(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        // A 32- or 64-bit integer from one GPR home to another is one move,
        // not through eax: a ternary's arm whose value is a Trunc or Bitcast
        // of a loaded field reached its join as `mov rax, rdi; mov edi, eax;
        // mov eax, edi; mov ebx, eax` (#1292). The 32-bit move zero-extends,
        // as the store through eax did.
        IROperand* src = (IROperand*)n.ops().get((u32)0);
        String* dh = homeOf(n.res());
        String* sh = (src.kind() == (u8)OPK_USE && src.val() != (IRValue*)0) ? homeOf(src.val()) : (String*)0;
        u32 gw = widthOfValue(n.res());
        if (dh != (String*)0 && sh != (String*)0 && !isXmmHome(dh) && !isXmmHome(sh)
            && gw >= (u32)4 && !CgCommon.isFloatTy(n.res().ty()))
            {
            u32 vw = gw >= (u32)8 ? (u32)8 : (u32)4;
            if (!(vw == (u32)8 && dh.equals(sh)))
                _out.appendFormat("\tmov\t%s, %s\n", regView(dh, vw).cString(), regView(sh, vw).cString());
            return;
            }
        load(src, (u8)'a');
        store((u8)'a', n.res());
        }

    // A reinterpret zero-extends, so a width change leaves no stale high bits.
    void emitReinterpret(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        loadZX((IROperand*)n.ops().get((u32)0), (u8)'a');
        store((u8)'a', n.res());
        }

    // An integer becomes a full 64-bit pointer (bug 360): a signed source is
    // sign-extended, an unsigned one zero-extended.
    void emitIntToPtr(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        loadIndex((IROperand*)n.ops().get((u32)0), (u8)'a');
        store((u8)'a', n.res());
        }

    void emitBinary(IRInsn* n, String* mn)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        u32 w = widthOfValue(n.res());
        if (w < (u32)4)
            w = (u32)4;
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        // imul takes an immediate ONLY in its three-operand form; the
        // two-address path below cannot spell one.
        //
        // And that immediate is an imm32, SIGN-EXTENDED — there is no
        // imul r64, r/m64, imm64. A wider multiplier silently lost its top
        // 32 bits here (x * 0x100000001B3 became x * 0x1B3 — the FNV-1a 64
        // prime, so every 64-bit hash disagreed with arm64). Wide constants
        // fall through to the general path, whose srcOperand stages them in
        // a register.
        if (mn.equals(String.withCString("imul")) && o1.kind() == (u8)OPK_IMMI && !(w == (u32)8 && (o1.imm() > (i64)2147483647 || o1.imm() < (i64)0 - (i64)2147483648)))
            {
            String* rh = homeOf(n.res());
            String* dst = rh != (String*)0 ? regView(rh, w) : reg((u8)'a', w);
            if (o0.kind() == (u8)OPK_USE)
                {
                String* src = srcOperand(o0, w, String.withCString(""));
                _out.appendFormat("\timul\t%s, %s, %s\n", dst.cString(), src.cString(),
                                  immText(o1).cString());
                }
            else
                {
                movOperand(o0, dst, w);
                _out.appendFormat("\timul\t%s, %s, %s\n", dst.cString(), dst.cString(),
                                  immText(o1).cString());
                }
            if (rh == (String*)0)
                store((u8)'a', n.res());
            return;
            }
        String* resHome = homeOf(n.res());
        // Two-address form when the result is homed: compute directly in the
        // result register rather than round-tripping through scratch. For a
        // commutative op, keep whichever operand already sits there.
        if (resHome != (String*)0 && (w == (u32)4 || w == (u32)8))
            {
            String* resR = regView(resHome, w);
            bool commut = !mn.equals(String.withCString("sub"));
            IROperand* keep = o0;
            IROperand* other = o1;
            if (commut && sameHome(o1, resHome))
                {
                keep = o1;
                other = o0;
                }
            bool keepInRes = sameHome(keep, resHome);
            // `other` is staged FIRST — into rcx if it currently lives in resR —
            // so producing `keep` into resR cannot clobber it.
            String* os = srcOperand(other, w, resR);
            if (!keepInRes)
                movOperand(keep, resR, w);
            _out.appendFormat("\t%s\t%s, %s\n", mn.cString(), resR.cString(), os.cString());
            return;
            }
        load(o0, (u8)'a');
        load(o1, (u8)'c');
        _out.appendFormat("\t%s\t%s, %s\n", mn.cString(), reg((u8)'a', w).cString(),
                          reg((u8)'c', w).cString());
        store((u8)'a', n.res());
        }

    bool sameHome(IROperand* op, String* home)
        {
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            return false;
        String* h = homeOf(op.val());
        return h != (String*)0 && h.equals(home);
        }

    void movOperand(IROperand* op, String* dst, u32 w)
        {
        if (op.kind() == (u8)OPK_IMMI)
            {
            _out.appendFormat("\tmov\t%s, %s\n", dst.cString(), immText(op).cString());
            return;
            }
        if (op.kind() == (u8)OPK_USE && op.val() != (IRValue*)0)
            {
            String* home = homeOf(op.val());
            if (home != (String*)0)
                {
                movFromHome(home, w, dst);
                return;
                }
            if (hasSlot(op.val()))
                {
                _out.appendFormat("\tmov\t%s, [rbp-%lu]\n", dst.cString(), slotOf(op.val()));
                return;
                }
            }
        _out.appendFormat("\tmov\t%s, 0\n", dst.cString());
        }

    // A right shift pulls the HIGH bits down, so a narrow operand loaded with
    // stale high bits gives garbage — the value is extended to the full shift
    // width first, arithmetically for AShr and with zeroes otherwise.
    void emitShift(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        u32 w = widthOfValue(n.res());
        if (w < (u32)4)
            w = (u32)4;
        u16 op = n.opc();
        bool ashr = op == opAShr;
        loadExt((IROperand*)n.ops().get((u32)0), (u8)'a', ashr, w);
        String* mn = String.withCString(op == opShl ? "shl"
                                                                             : (op == opLShr ? "shr" : "sar"));
        IROperand* cnt = (IROperand*)n.ops().get((u32)1);
        if (cnt.kind() == (u8)OPK_IMMI)
            {
            // The CPU masks cl the same way, so the constant is masked to match.
            i32 c = cnt.imm() & (w == (u32)8 ? (i32)63 : (i32)31);
            _out.appendFormat("\t%s\t%s, %ld\n", mn.cString(), reg((u8)'a', w).cString(), c);
            }
        else
            {
            load(cnt, (u8)'c');
            _out.appendFormat("\t%s\t%s, cl\n", mn.cString(), reg((u8)'a', w).cString());
            }
        store((u8)'a', n.res());
        }

    void emitUnary(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)1)
            return;
        u32 w = widthOfValue(n.res());
        if (w < (u32)4)
            w = (u32)4;
        load((IROperand*)n.ops().get((u32)0), (u8)'a');
        _out.appendFormat("\t%s\t%s\n", n.isOp(opNeg) ? "neg" : "not",
                          reg((u8)'a', w).cString());
        store((u8)'a', n.res());
        }

    void emitICmp(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        // Fused into a Select: the compare is re-issued at the cmov so the
        // flags reach it directly. Nothing to emit here.
        if (inSelSkip(n.res()))
            return;
        String* p = n.pred();
        bool sg = isSignedPred(p);
        IROperand* o0 = (IROperand*)n.ops().get((u32)0);
        IROperand* o1 = (IROperand*)n.ops().get((u32)1);
        u32 wl = o0.kind() == (u8)OPK_USE ? widthOfValue(o0.val()) : (u32)4;
        u32 wr = o1.kind() == (u8)OPK_USE ? widthOfValue(o1.val()) : (u32)4;
        u32 w = wl > wr ? wl : wr;
        if (w < (u32)4)
            w = (u32)4;
        // A left operand already in a GPR home at the compare's width is
        // compared where it sits (no `mov eax, home` first).
        String* A = reg((u8)'a', w);
        String* h0 = o0.kind() == (u8)OPK_USE && o0.val() != (IRValue*)0 ? homeOf(o0.val()) : (String*)0;
        if (h0 != (String*)0 && !isXmmHome(h0) && widthOfValue(o0.val()) == w)
            A = regView(h0, w);
        else
            loadExt(o0, (u8)'a', sg, w);
        // FOLD A CONSTANT RIGHT-HAND SIDE. x86 has `cmp r32, imm32` and
        // `cmp r64, imm32` (sign-extended); nothing used either, so every
        // comparison against a literal cost an extra `mov` into rcx first, in
        // every loop guard in every program. arm64 folds the same operand from
        // the same IR, which already carries it as an immediate.
        //
        // Against ZERO, `test r, r` sets the same flags with no immediate at
        // all — but only for equality and the unsigned predicates, because
        // `test` clears CF and OF and the signed tests read those.
        bool folded = false;
        if (o1.kind() == (u8)OPK_IMMI)
            {
            i64 k = o1.imm();
            // A narrow left operand's extension applies to the immediate too
            // (the reference explains).
            if (wl < (u32)4)
                {
                u32 bits = wl * (u32)8;
                i64 mask = ((i64)1 << (i64)bits) - (i64)1;
                i64 u = k & mask;
                k = sg && u >= ((i64)1 << (i64)(bits - (u32)1)) ? u - ((i64)1 << (i64)bits) : u;
                }
            bool fits = w <= (u32)4 || (k >= (i64)-2147483648 && k <= (i64)2147483647);
            if (fits)
                {
                bool zeroOK = k == (i64)0
                              && (p.equals(String.withCString("EQ")) || p.equals(String.withCString("NE"))
                                  || p.equals(String.withCString("ULT")) || p.equals(String.withCString("UGE")));
                if (zeroOK)
                    {
                    _out.appendFormat("\ttest\t%s, %s\n", A.cString(), A.cString());
                    folded = true;
                    }
                else
                    {
                    // Print a 32-bit immediate in its SIGNED reading: the bit
                    // pattern is what a 32-bit compare tests, and `cmp eax, -1`
                    // takes the sign-extended imm8 encoding where
                    // `cmp eax, 4294967295` takes imm32. The assembler chooses
                    // by whether the printed value fits a signed byte.
                    i64 pk = w == (u32)4 ? (i64)(i32)k : k;
                    _out.appendCString("\tcmp\t");
                    _out.append(A);
                    _out.appendCString(", ");
                    _out.append(String.withI64(pk));
                    _out.appendCString("\n");
                    folded = true;
                    }
                }
            }
        if (!folded)
            {
            loadExt(o1, (u8)'c', sg, w);
            _out.appendFormat("\tcmp\t%s, %s\n", A.cString(), reg((u8)'c', w).cString());
            }
        // Fused into the block's CondBranch: the flags reach the branch, so no
        // boolean is materialised.
        if (inFused(n.res()))
            return;
        // Into a GPR home directly: a one-byte boolean home is only ever read
        // at its own width, so setcc alone is the whole store.
        String* rh = homeOf(n.res());
        if (rh != (String*)0 && !isXmmHome(rh) && widthOfValue(n.res()) == (u32)1)
            {
            _out.appendFormat("\t%s\t%s\n", setccFor(p).cString(), regView(rh, (u32)1).cString());
            return;
            }
        _out.appendFormat("\t%s\tal\n\tmovzx\teax, al\n", setccFor(p).cString());
        store((u8)'a', n.res());
        }

    bool inFused(IRValue* v)
        {
        return _fusedCmp != (Map*)0 && v != (IRValue*)0 && _fusedCmp.get((Hashable*)v) != (Object*)0;
        }

    bool inSelSkip(IRValue* v)
        {
        return _selSkip != (Map*)0 && v != (IRValue*)0 && _selSkip.get((Hashable*)v) != (Object*)0;
        }

    // cmov taken when the ICmp predicate is FALSE — a fused Select moves its
    // FALSE value over the true one already in the destination.
    static String* cmovForNegated(String* p)
        {
        if (p == (String*)0)
            return String.withCString("cmovne");
        if (p.equals(String.withCString("EQ")))
            return String.withCString("cmovne");
        if (p.equals(String.withCString("NE")))
            return String.withCString("cmove");
        if (p.equals(String.withCString("SLT")))
            return String.withCString("cmovge");
        if (p.equals(String.withCString("SLE")))
            return String.withCString("cmovg");
        if (p.equals(String.withCString("SGT")))
            return String.withCString("cmovle");
        if (p.equals(String.withCString("SGE")))
            return String.withCString("cmovl");
        if (p.equals(String.withCString("ULT")))
            return String.withCString("cmovae");
        if (p.equals(String.withCString("ULE")))
            return String.withCString("cmova");
        if (p.equals(String.withCString("UGT")))
            return String.withCString("cmovbe");
        if (p.equals(String.withCString("UGE")))
            return String.withCString("cmovb");
        return String.withCString("cmovne");
        }

    Map* _fusedCmp;
    Map* _selSkip;
    Map* _selCmp;
    // A float Select's true value made only where it is chosen: an FAdd,
    // FSub, FMul or FDiv in the same block whose one use is that arm is not
    // emitted at its own site; the Select computes it after its branch, into
    // the result (perlin's `c ? 0.0 - u : u` paid the load and the subtract
    // every time, where GCC branches over them). Its operands are read at the
    // Select (the allocator's selInfo hook, keyed by the arm), and its result
    // has no home. As the reference's sSelSink.
    Map* _selSink;
    Map* _fmaUc;     // value -> its use count, for fmaPair
    Map* _aligned;   // pinned large arrays placed on a 64-byte boundary
    bool _fmaOk;     // this function's code has FMA (an avx2/avx512 copy, or a build that has it)
    bool _buildFma;  // the build needs an FMA CPU (-mavx2, -msimd=avx512)
    bool _buildAvx512;  // the build needs an AVX-512 CPU (-march=x86-64-v4)
    bool _avx512Ok;  // this function may use AVX-512 instructions
    Map* _fZero;     // the float Consts that are +0.0 (made by xorps, not loaded)
    Map* _splatVec;  // this function's VSplat results (every lane the same)
    Map* _vlFold;    // a VLoad folded into its one vector-binop reader -> the VLoad
    bool _vexOk;     // this function is an avx2/avx512 copy: three-operand forms
    // A signed 32-bit value known to be non-negative: an And with a mask from
    // 0 to 2^31 - 1, or such a value plus a constant that keeps it under 2^31
    // (`X + 1` with X = h & 255: at most 256); the map holds its largest
    // value. As an index it is read as its 64-bit home directly, as
    // an unsigned one is (its home was written by a 32-bit op, so the upper
    // half is clear, and it has no sign to extend). A C program's indices are
    // all signed (LLVM's i32), and perlin's `perm[X & 255]` paid a movsxd for
    // each. As the reference's sNonNeg.
    Map* _nonNeg;

    static bool isSignedPred(String* p)
        {
        if (p == (String*)0)
            return false;
        return p.equals(String.withCString("SLT")) || p.equals(String.withCString("SLE")) || p.equals(String.withCString("SGT")) || p.equals(String.withCString("SGE"));
        }

    static String* setccFor(String* p)
        {
        if (p == (String*)0)
            return String.withCString("sete");
        if (p.equals(String.withCString("EQ")))
            return String.withCString("sete");
        if (p.equals(String.withCString("NE")))
            return String.withCString("setne");
        if (p.equals(String.withCString("SLT")))
            return String.withCString("setl");
        if (p.equals(String.withCString("SLE")))
            return String.withCString("setle");
        if (p.equals(String.withCString("SGT")))
            return String.withCString("setg");
        if (p.equals(String.withCString("SGE")))
            return String.withCString("setge");
        if (p.equals(String.withCString("ULT")))
            return String.withCString("setb");
        if (p.equals(String.withCString("ULE")))
            return String.withCString("setbe");
        if (p.equals(String.withCString("UGT")))
            return String.withCString("seta");
        if (p.equals(String.withCString("UGE")))
            return String.withCString("setae");
        return String.withCString("sete");
        }

    // cond ? a : b, branchless.
    void emitSelect(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)3)
            return;
        if (CgCommon.isFloatTy(n.res().ty()))
            {
            if (_fn != (IRFunc*)0 && _fn.constantTime())
                emitSelectFCt(n);
            else
                emitSelectF(n);
            return;
            }
        u32 w = widthOfValue(n.res());
        if (w < (u32)4)
            w = (u32)4;
        load((IROperand*)n.ops().get((u32)1), (u8)'a');   // the true value
        load((IROperand*)n.ops().get((u32)2), (u8)'d');   // the false value
        // The condition is an ICmp read only here: re-issue its compare now
        // (rax/rdx hold the two values, rcx is free) and let the cmov read the
        // flags. Take the FALSE value when the predicate does not hold.
        IRInsn* scmp = _selCmp == (Map*)0 ? (IRInsn*)0 : (IRInsn*)_selCmp.get((Hashable*)n.res());
        IROperand* c0 = (IROperand*)n.ops().get((u32)0);
        if (scmp != (IRInsn*)0 && c0.kind() == (u8)OPK_USE && inSelSkip(c0.val()))
            {
            String* sp = scmp.pred();
            emitSelCompare(scmp);
            _out.appendFormat("\t%s\t%s, %s\n", cmovForNegated(sp).cString(),
                              reg((u8)'a', w).cString(), reg((u8)'d', w).cString());
            store((u8)'a', n.res());
            return;
            }
        loadZX(c0, (u8)'c'); // the condition
        u32 ccw = condWidth(c0);
        _out.appendFormat("\ttest\t%s, %s\n", reg((u8)'c', ccw).cString(), reg((u8)'c', ccw).cString());
        _out.appendFormat("\tcmove\t%s, %s\n", reg((u8)'a', w).cString(), reg((u8)'d', w).cString());
        store((u8)'a', n.res());
        }

    // A float select in a `:constantTime` function: branchless (#1040, rule 1).
    // Both values go through rdx and rax (loadF writes no GPR) and the integer
    // select's cmov picks one; slower than emitSelectF's branch, which is why
    // only here. As the reference.
    void emitSelectFCt(IRInsn* n)
        {
        bool d64 = IRType.is(n.res().ty(), tyF64);
        u32 w = d64 ? (u32)8 : (u32)4;
        string mv = d64 ? "movq" : "movd";
        loadF((IROperand*)n.ops().get((u32)1), String.withCString("xmm0"));
        _out.appendFormat("\t%s\t%s, xmm0\n", mv, reg((u8)'a', w).cString());
        loadF((IROperand*)n.ops().get((u32)2), String.withCString("xmm0"));
        _out.appendFormat("\t%s\t%s, xmm0\n", mv, reg((u8)'d', w).cString());
        IRInsn* scmp = _selCmp == (Map*)0 ? (IRInsn*)0 : (IRInsn*)_selCmp.get((Hashable*)n.res());
        IROperand* c0 = (IROperand*)n.ops().get((u32)0);
        if (scmp != (IRInsn*)0 && c0.kind() == (u8)OPK_USE && inSelSkip(c0.val()))
            {
            emitSelCompare(scmp);
            _out.appendFormat("\t%s\t%s, %s\n", cmovForNegated(scmp.pred()).cString(),
                              reg((u8)'a', w).cString(), reg((u8)'d', w).cString());
            }
        else
            {
            loadZX(c0, (u8)'c');
            u32 ccw = condWidth(c0);
            _out.appendFormat("\ttest\t%s, %s\n", reg((u8)'c', ccw).cString(), reg((u8)'c', ccw).cString());
            _out.appendFormat("\tcmove\t%s, %s\n", reg((u8)'a', w).cString(), reg((u8)'d', w).cString());
            }
        _out.appendFormat("\t%s\txmm0, %s\n", mv, reg((u8)'a', w).cString());
        storeF(String.withCString("xmm0"), n.res());
        }

    // A float cond ? a : b. There is no cmov for xmm, and staging both values
    // through rax/rdx cost three movd and a cmov per select — perlin's grad
    // spent 16 of them per octave. Instead: the false value into the
    // destination, the compare, and a branch around moving the true value in
    // (what LLVM emits for an integer condition on SSE).
    // The flags of a Select-fused compare (_selCmp): `cmp`/`test` of the
    // ICmp's left side, or for the stand-in And of a fused `(x & m) == 0`,
    // `test x, m` on x where it is homed. rcx is the scratch; rax/rdx may
    // hold the arms.
    void emitSelCompare(IRInsn* scmp)
        {
        String* sp = scmp.pred();
        IROperand* so0 = (IROperand*)scmp.ops().get((u32)0);
        u32 cw = so0.kind() == (u8)OPK_USE ? widthOfValue(so0.val()) : (u32)4;
        if (cw < (u32)4)
            cw = (u32)4;
        if (scmp.isOp(opAnd))
            {
            i64 m = ((IROperand*)scmp.ops().get((u32)1)).imm();
            String* h = so0.val() != (IRValue*)0 ? homeOf(so0.val()) : (String*)0;
            String* r = (String*)0;
            if (h != (String*)0 && !isXmmHome(h))
                r = regView(h, cw);
            else
                {
                loadZX(so0, (u8)'c');
                r = reg((u8)'c', cw);
                }
            _out.appendCString("\ttest\t");
            _out.append(r);
            _out.appendCString(", ");
            _out.append(String.withI64(m));
            _out.appendCString("\n");
            return;
            }
        bool ssg = isSignedPred(sp);
        loadExt(so0, (u8)'c', ssg, cw);
        i64 k = ((IROperand*)scmp.ops().get((u32)1)).imm();
        // The immediate extended as the narrow left side was (the reference
        // explains).
        u32 nw = so0.kind() == (u8)OPK_USE ? widthOfValue(so0.val()) : (u32)4;
        if (nw < (u32)4)
            {
            u32 bits = nw * (u32)8;
            i64 u = k & (((i64)1 << (i64)bits) - (i64)1);
            k = ssg && u >= ((i64)1 << (i64)(bits - (u32)1)) ? u - ((i64)1 << (i64)bits) : u;
            }
        bool zeroOK = k == (i64)0
                      && (sp.equals(String.withCString("EQ")) || sp.equals(String.withCString("NE"))
                          || sp.equals(String.withCString("ULT")) || sp.equals(String.withCString("UGE")));
        if (zeroOK)
            _out.appendFormat("\ttest\t%s, %s\n", reg((u8)'c', cw).cString(),
                              reg((u8)'c', cw).cString());
        else
            {
            i64 pk = cw == (u32)4 ? (i64)(i32)k : k;
            _out.appendCString("\tcmp\t");
            _out.append(reg((u8)'c', cw));
            _out.appendCString(", ");
            _out.append(String.withI64(pk));
            _out.appendCString("\n");
            }
        }

    void emitSelectF(IRInsn* n)
        {
        IROperand* tv = (IROperand*)n.ops().get((u32)1);
        IROperand* fv = (IROperand*)n.ops().get((u32)2);
        // The result's own home, unless the true value lives there (loading
        // the false value first would destroy it).
        String* d = homeOf(n.res());
        IRInsn* sink = _selSink == (Map*)0 ? (IRInsn*)0 : (IRInsn*)_selSink.get((Hashable*)n.res());
        if (!isXmmHome(d))
            d = String.withCString("xmm0");
        else if (tv.kind() == (u8)OPK_USE && tv.val() != (IRValue*)0 && tv.val() != fv.val())
            {
            String* th = homeOf(tv.val());
            if (isXmmHome(th) && th.equals(d))
                d = String.withCString("xmm0");
            }
        // A sunk true value is computed into d after the branch: none of its
        // operands may live in d, which the false value is loaded into first.
        // An avx copy computes it in one three-operand instruction, which
        // reads before it writes, so there the false value itself may be one
        // of them: d already holds it. perlin's `g & 2 ? 0 - 2v : 2v` went
        // through xmm0 and back, two copies a gradient.
        if (sink != (IRInsn*)0)
            for (u32 k = (u32)0; k < sink.ops().count(); k = k + (u32)1)
                {
                IROperand* so = (IROperand*)sink.ops().get(k);
                if (so.kind() == (u8)OPK_USE && so.val() != (IRValue*)0)
                    {
                    String* sh = homeOf(so.val());
                    bool held = _vexOk && fv.kind() == (u8)OPK_USE && fv.val() == so.val();
                    if (sh != (String*)0 && sh.equals(d) && !held)
                        d = String.withCString("xmm0");
                    }
                }
        loadF(fv, d);
        u32 lbl = _arcLabel;
        _arcLabel = _arcLabel + (u32)1;
        emitSelBranch(n, lbl);
        if (sink != (IRInsn*)0)
            {
            IROperand* o0 = (IROperand*)sink.ops().get((u32)0);
            IROperand* o1 = (IROperand*)sink.ops().get((u32)1);
            // The three-operand form needs d to be a home of its own: its
            // first source goes through the xmm0 scratch when it has none.
            bool three = _vexOk && !d.equals(String.withCString("xmm0"));
            String* A = d;
            if (three && o0.kind() == (u8)OPK_USE && o0.val() != (IRValue*)0 && isXmmHome(homeOf(o0.val())))
                A = homeOf(o0.val());
            else if (three)
                {
                A = String.withCString("xmm0");
                loadF(o0, A);
                }
            else
                loadF(o0, d);
            String* S;
            if (o1.kind() == (u8)OPK_USE && o1.val() != (IRValue*)0 && !isXmmHome(homeOf(o1.val()))
                && hasSlot(o1.val()))
                S = String.withFormat("[rbp-%lu]", slotOf(o1.val()));
            else
                S = fsrcFor(o1);
            u16 sop = sink.opc();
            string mn = sop == opFAdd ? "add"
                        : (sop == opFSub ? "sub"
                           : (sop == opFMul ? "mul" : "div"));
            if (three)
                _out.appendFormat("\tv%s%s\t%s, %s, %s\n", mn, IRType.is(n.res().ty(), tyF64) ? "sd" : "ss",
                                  d.cString(), A.cString(), S.cString());
            else
                _out.appendFormat("\t%s%s\t%s, %s\n", mn, IRType.is(n.res().ty(), tyF64) ? "sd" : "ss",
                                  d.cString(), S.cString());
            }
        else
            loadF(tv, d);
        _out.appendFormat(".L_fsel_%lu:\n", lbl);
        storeF(d, n.res());
        }

    // The branch of a float select: past the move of the true value when the
    // condition does not hold.
    void emitSelBranch(IRInsn* n, u32 lbl)
        {
        IRInsn* scmp = _selCmp == (Map*)0 ? (IRInsn*)0 : (IRInsn*)_selCmp.get((Hashable*)n.res());
        IROperand* c0 = (IROperand*)n.ops().get((u32)0);
        if (scmp != (IRInsn*)0 && c0.kind() == (u8)OPK_USE && inSelSkip(c0.val()))
            {
            String* sp = scmp.pred();
            emitSelCompare(scmp);
            _out.appendFormat("\t%s\t.L_fsel_%lu\n", jccForNegated(sp).cString(), lbl);
            }
        else
            {
            // A condition already in a GPR home is tested where it sits, at
            // its own width (a bool home has only its low byte written).
            String* ch = c0.kind() == (u8)OPK_USE && c0.val() != (IRValue*)0 ? homeOf(c0.val()) : (String*)0;
            String* cr;
            if (ch != (String*)0 && !isXmmHome(ch))
                {
                u32 vw = widthOfValue(c0.val());
                cr = regView(ch, vw >= (u32)8 ? (u32)8 : (vw >= (u32)4 ? (u32)4 : (vw >= (u32)2 ? (u32)2 : (u32)1)));
                }
            else
                {
                loadZX(c0, (u8)'c');
                cr = reg((u8)'c', condWidth(c0));
                }
            _out.appendFormat("\ttest\t%s, %s\n\tje\t.L_fsel_%lu\n", cr.cString(), cr.cString(), lbl);
            }
        }

    // Two float selects in a row on the same condition (perlin's grad() picks
    // u and v on one `g < 4`) as one branch: both false values in, one test,
    // both true values in. Only when each result has its own xmm home, the
    // two differ, neither is where one of the four arms lives (an early write
    // would destroy it), and the second does not read the first's result. As
    // the reference's selPair:with:.
    // ── Fused multiply-add (:goal(speed) only) ──────────────────────────
    //
    // A product used once, by the contract-marked FAdd/FSub straight after it
    // (fp-contract: code under :goal(speed)), is one vfmadd231 / vfmsub231 /
    // vfnmadd231 in a copy that has FMA, rounding once. Plain code is never
    // marked, so its answer does not depend on the CPU (owner, 2026-10-26).
    // Adjacent, so the product's operands are still in their homes at the
    // add: nothing is emitted between. Its first operand must be in a register
    // or a slot (loaded into xmm1), its second in a register or a slot (read
    // from memory, as the instruction allows).
    bool fmaPair(IRInsn* a, IRInsn* b)
        {
        if (!_fmaOk || _fmaUc == (Map*)0)
            return false;
        if ((_vRemat != (Map*)0 && _vRemat.count() != (u32)0) || (_vSpill != (Map*)0 && _vSpill.count() != (u32)0))
            return false;
        if (!a.isOp(opFMul) || a.res() == (IRValue*)0 || a.ops().count() < 2)
            return false;
        if (!b.isOp(opFAdd) && !b.isOp(opFSub))
            return false;
        if (b.pred() == (String*)0 || !b.pred().equals(String.withCString("contract")))
            return false;
        if (b.res() == (IRValue*)0 || b.ops().count() < (u32)2 || !b.res().ty().equals(a.res().ty()))
            return false;
        // Not an add a float Select computes after its branch (_selSink): the
        // Select emits that add again in its arm, reading the product, which
        // the pair never wrote (#193: C's `c ? 0.0f - 2.0f * v : 2.0f * v`).
        if (inSelSkip(b.res()) || inSelSkip(a.res()))
            return false;
        if (useCount(_fmaUc, a.res()) != (u32)1)
            return false;
        IROperand* b0 = (IROperand*)b.ops().get((u32)0);
        IROperand* b1 = (IROperand*)b.ops().get((u32)1);
        bool p0 = b0.kind() == (u8)OPK_USE && b0.val() == a.res();
        bool p1 = b1.kind() == (u8)OPK_USE && b1.val() == a.res();
        if (p0 == p1)
            return false;
        IROperand* c = p0 ? b1 : b0;
        if (c.kind() != (u8)OPK_USE || c.val() == (IRValue*)0)
            return false;
        if (!isXmmHome(homeOf(c.val())) && !hasSlot(c.val()))
            return false;
        for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
            {
            IROperand* o = (IROperand*)a.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                return false;
            if (!isXmmHome(homeOf(o.val())) && !hasSlot(o.val()))
                return false;
            }
        return true;
        }

    // The vector form (the reference's vfmaPair explains): a VMul over float
    // lanes used once, by the contract-marked VAdd/VSub straight after it.
    bool vfmaPair(IRInsn* a, IRInsn* b)
        {
        if (!_fmaOk || _fmaUc == (Map*)0 || _vec == (Map*)0)
            return false;
        if ((_vRemat != (Map*)0 && _vRemat.count() != (u32)0) || (_vSpill != (Map*)0 && _vSpill.count() != (u32)0))
            return false;
        if (!a.isOp(opVMul) || a.res() == (IRValue*)0 || a.ops().count() < 2)
            return false;
        if (!b.isOp(opVAdd) && !b.isOp(opVSub))
            return false;
        if (b.pred() == (String*)0 || !b.pred().equals(String.withCString("contract")))
            return false;
        if (b.res() == (IRValue*)0 || b.ops().count() < (u32)2)
            return false;
        String* lane = laneOf(b.res().ty());
        if (lane == (String*)0 || (!IRType.is(lane, tyF32) && !IRType.is(lane, tyF64)))
            return false;
        String* al = laneOf(a.res().ty());
        if (al == (String*)0 || !al.equals(lane))
            return false;
        if (useCount(_fmaUc, a.res()) != (u32)1)
            return false;
        IROperand* b0 = (IROperand*)b.ops().get((u32)0);
        IROperand* b1 = (IROperand*)b.ops().get((u32)1);
        bool p0 = b0.kind() == (u8)OPK_USE && b0.val() == a.res();
        bool p1 = b1.kind() == (u8)OPK_USE && b1.val() == a.res();
        if (p0 == p1)
            return false;
        IROperand* c = p0 ? b1 : b0;
        if (c.kind() != (u8)OPK_USE || vecOf(c.val()) == (String*)0)
            return false;
        if (vecOf(b.res()) == (String*)0)
            return false;
        for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
            {
            IROperand* o = (IROperand*)a.ops().get(k);
            if (o.kind() != (u8)OPK_USE || vecOf(o.val()) == (String*)0)
                return false;
            }
        return true;
        }

    void emitVfmaPair(IRInsn* a, IRInsn* b)
        {
        string sfx = IRType.is(laneOf(b.res().ty()), tyF64) ? "pd" : "ps";
        IROperand* b0 = (IROperand*)b.ops().get((u32)0);
        bool p0 = b0.kind() == (u8)OPK_USE && b0.val() == a.res();
        IROperand* c = p0 ? (IROperand*)b.ops().get((u32)1) : b0;
        string op = b.isOp(opVAdd) ? "vfmadd" : (p0 ? "vfmsub" : "vfnmadd");
        String* A = vecOf(((IROperand*)a.ops().get((u32)0)).val());
        String* B = vecOf(((IROperand*)a.ops().get((u32)1)).val());
        String* C = vecOf(c.val());
        String* D = vecOf(b.res());
        if (D.equals(C))
            _out.appendFormat("\t%s231%s\t%s, %s, %s\n", op, sfx, D.cString(), A.cString(), B.cString());
        else if (D.equals(A))
            _out.appendFormat("\t%s213%s\t%s, %s, %s\n", op, sfx, D.cString(), B.cString(), C.cString());
        else if (D.equals(B))
            _out.appendFormat("\t%s213%s\t%s, %s, %s\n", op, sfx, D.cString(), A.cString(), C.cString());
        else
            _out.appendFormat("\tvmovaps\t%s, %s\n\t%s231%s\t%s, %s, %s\n", D.cString(), C.cString(), op, sfx,
                              D.cString(), A.cString(), B.cString());
        }

    void emitFmaPair(IRInsn* a, IRInsn* b)
        {
        bool d = IRType.is(b.res().ty(), tyF64);
        string sfx = d ? "sd" : "ss";
        IROperand* A = (IROperand*)a.ops().get((u32)0);
        IROperand* B = (IROperand*)a.ops().get((u32)1);
        IROperand* b0 = (IROperand*)b.ops().get((u32)0);
        bool p0 = b0.kind() == (u8)OPK_USE && b0.val() == a.res();
        IROperand* c = p0 ? (IROperand*)b.ops().get((u32)1) : b0;
        // a*b + c, a*b - c, c - a*b; the form's number says which operand
        // the destination is (231: the addend, 213: a factor).
        string op = b.isOp(opFAdd) ? "vfmadd" : (p0 ? "vfmsub" : "vfnmadd");
        String* Ah = homeOf(A.val());
        String* Bh = homeOf(B.val());
        String* Ch = homeOf(c.val());
        String* R = homeOf(b.res());
        bool aR = isXmmHome(Ah);
        bool bR = isXmmHome(Bh);
        bool cR = isXmmHome(Ch);
        if (isXmmHome(R))
            {
            // The addend already in the result's register: R += A*B.
            if (cR && Ch.equals(R))
                {
                String* Ar = aR ? Ah : fmaLoad(A, String.withCString("xmm1"));
                String* Bs = bR ? Bh : fmaMem(B);
                _out.appendFormat("\t%s231%s\t%s, %s, %s\n", op, sfx, R.cString(), Ar.cString(), Bs.cString());
                return;
                }
            // A factor's register is the result's (it dies here): R = R*other + C.
            if ((aR && Ah.equals(R)) || (bR && Bh.equals(R)))
                {
                IROperand* o = aR && Ah.equals(R) ? B : A;
                String* oh = homeOf(o.val());
                String* Or = isXmmHome(oh) ? oh : fmaLoad(o, String.withCString("xmm1"));
                String* Cs = cR ? Ch : fmaMem(c);
                _out.appendFormat("\t%s213%s\t%s, %s, %s\n", op, sfx, R.cString(), Or.cString(), Cs.cString());
                return;
                }
            // The addend in memory (a constant's slot): R = A, then R = R*B + [C].
            if (!cR)
                {
                loadF(A, R);
                String* Br = bR ? Bh : fmaLoad(B, String.withCString("xmm1"));
                _out.appendFormat("\t%s213%s\t%s, %s, %s\n", op, sfx, R.cString(), Br.cString(), fmaMem(c).cString());
                return;
                }
            // The addend in another register: R = C, then R += A*B.
            loadF(c, R);
            String* Ar2 = aR ? Ah : fmaLoad(A, String.withCString("xmm1"));
            String* Bs2 = bR ? Bh : fmaMem(B);
            _out.appendFormat("\t%s231%s\t%s, %s, %s\n", op, sfx, R.cString(), Ar2.cString(), Bs2.cString());
            return;
            }
        // The result lives in a slot: through xmm0.
        String* Ar3 = aR ? Ah : fmaLoad(A, String.withCString("xmm1"));
        String* Bs3 = bR ? Bh : fmaMem(B);
        String* x0 = String.withCString("xmm0");
        loadF(c, x0);
        _out.appendFormat("\t%s231%s\t%s, %s, %s\n", op, sfx, x0.cString(), Ar3.cString(), Bs3.cString());
        storeF(x0, b.res());
        }

    // A factor not in a register, loaded into the given scratch.
    String* fmaLoad(IROperand* o, String* x)
        {
        loadF(o, x);
        return x;
        }

    // A value not in a register, read from its slot.
    String* fmaMem(IROperand* o)
        {
        return String.withFormat("[rbp-%lu]", slotOf(o.val()));
        }

    // Two float selects on one condition, apart: the later moved up beside
    // the earlier, so selPair tests the condition once (perlin.cpp's grad,
    // whose u and v clang's passes leave apart, #705). Only where every
    // operand of the later one is defined before the earlier one's place and
    // within a few instructions; before slots and homes are assigned.
    void pairSelects(IRFunc* fn)
        {
        for (u32 bi = (u32)0; bi < fn.blocks().count(); bi = bi + (u32)1)
            {
            Array* ins = ((IRBlock*)fn.blocks().get(bi)).insns();
            for (u32 i = (u32)0; i + (u32)2 < ins.count(); i = i + (u32)1)
                {
                IRInsn* a = (IRInsn*)ins.get(i);
                if (!a.isOp(opSelect) || a.res() == (IRValue*)0 || a.ops().count() < (u32)3
                    || !CgCommon.isFloatTy(a.res().ty()))
                    continue;
                IROperand* ca = (IROperand*)a.ops().get((u32)0);
                if (ca.kind() != (u8)OPK_USE || ca.val() == (IRValue*)0)
                    continue;
                IRInsn* nx = (IRInsn*)ins.get(i + (u32)1);
                if (nx.isOp(opSelect) && nx.ops().count() >= (u32)3
                    && ((IROperand*)nx.ops().get((u32)0)).kind() == (u8)OPK_USE
                    && ((IROperand*)nx.ops().get((u32)0)).val() == ca.val())
                    continue;
                Map* later = new Map();
                for (u32 j = i + (u32)1; j < ins.count() && j <= i + (u32)12; j = j + (u32)1)
                    {
                    IRInsn* b = (IRInsn*)ins.get(j);
                    bool same = b.isOp(opSelect) && b.res() != (IRValue*)0 && b.ops().count() >= (u32)3
                                && CgCommon.isFloatTy(b.res().ty())
                                && ((IROperand*)b.ops().get((u32)0)).kind() == (u8)OPK_USE
                                && ((IROperand*)b.ops().get((u32)0)).val() == ca.val();
                    if (same)
                        {
                        bool ok = true;
                        for (u32 k = (u32)0; k < b.ops().count() && ok; k = k + (u32)1)
                            {
                            IROperand* o = (IROperand*)b.ops().get(k);
                            if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0
                                && (o.val() == a.res() || later.get((Hashable*)o.val()) != (Object*)0))
                                ok = false;
                            }
                        if (ok)
                            {
                            ins.removeAt(j);
                            ins.insert(i + (u32)1, (Object*)b);
                            }
                        break;
                        }
                    if (b.res() != (IRValue*)0)
                        later.set((Hashable*)b.res(), (Object*)b);
                    }
                }
            }
        }

    bool selPair(IRInsn* a, IRInsn* b)
        {
        if ((_vRemat != (Map*)0 && _vRemat.count() != (u32)0) || (_vSpill != (Map*)0 && _vSpill.count() != (u32)0))
            return false;
        // A pair shares one branch: not in a `:constantTime` function (#1040).
        if (_fn != (IRFunc*)0 && _fn.constantTime())
            return false;
        if (_selSink != (Map*)0 && a.res() != (IRValue*)0 && b.res() != (IRValue*)0
            && (_selSink.get((Hashable*)a.res()) != (Object*)0 || _selSink.get((Hashable*)b.res()) != (Object*)0))
            return false;
        if (!a.isOp(opSelect) || !b.isOp(opSelect))
            return false;
        if (a.res() == (IRValue*)0 || b.res() == (IRValue*)0 || a.ops().count() < (u32)3 || b.ops().count() < (u32)3)
            return false;
        if (!CgCommon.isFloatTy(a.res().ty()) || !CgCommon.isFloatTy(b.res().ty()))
            return false;
        IROperand* ca = (IROperand*)a.ops().get((u32)0);
        IROperand* cb = (IROperand*)b.ops().get((u32)0);
        if (ca.kind() != (u8)OPK_USE || cb.kind() != (u8)OPK_USE || ca.val() == (IRValue*)0 || ca.val() != cb.val())
            return false;
        String* d1 = homeOf(a.res());
        String* d2 = homeOf(b.res());
        if (d1 == (String*)0 || d2 == (String*)0 || !isXmmHome(d1) || !isXmmHome(d2) || d1.equals(d2))
            return false;
        for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
            {
            IROperand* o = (IROperand*)(k < (u32)2 ? a : b).ops().get((u32)1 + (k & (u32)1));
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                continue;
            if (k >= (u32)2 && o.val() == a.res())
                return false;
            String* h = homeOf(o.val());
            if (h != (String*)0 && (h.equals(d1) || h.equals(d2)))
                return false;
            }
        return true;
        }

    // Two selects on one condition: each path writes its pair once (#24).
    // Loading the false values, then branching past the true values written
    // over them, made one path two moves and the other four; perlin's u/v
    // swap is this pair, 16 times in its octave loop (0.65% on Zen 5).
    void emitSelectPair(IRInsn* a, IRInsn* b)
        {
        String* d1 = homeOf(a.res());
        String* d2 = homeOf(b.res());
        u32 lbl = _arcLabel;
        _arcLabel = _arcLabel + (u32)1;
        emitSelBranch(a, lbl);
        loadF((IROperand*)a.ops().get((u32)1), d1);
        loadF((IROperand*)b.ops().get((u32)1), d2);
        _out.appendFormat("\tjmp\t.L_fsel_%lu_j\n.L_fsel_%lu:\n", lbl, lbl);
        loadF((IROperand*)a.ops().get((u32)2), d1);
        loadF((IROperand*)b.ops().get((u32)2), d2);
        _out.appendFormat(".L_fsel_%lu_j:\n", lbl);
        storeF(d1, a.res());
        storeF(d2, b.res());
        }

    // x86 division: the dividend in eax, the divisor in ecx; the quotient comes
    // back in eax and the remainder in edx. Signed needs cdq first, unsigned a
    // zeroed edx.
    void emitDivRem(IRInsn* n)
        {
        if (n.res() == (IRValue*)0 || n.ops().count() < (u32)2)
            return;
        u16 op = n.opc();
        bool sgned = op == opSDiv || op == opSRem;
        bool rem = op == opURem || op == opSRem;
        u32 w = widthOfValue(n.res());
        if (w < (u32)4)
            w = (u32)4;
        // A constant divisor becomes a reciprocal multiply, avoiding the
        // 20-to-40-cycle div. Every xtc integer type is at most 32 bits, so the
        // dividend extends to 32 and one W=32 magic serves every width.
        // 64 bits (#309): mul/imul by a 64-bit magic leave the high half in rdx.
        i64 dC64 = (i64)0;
        if (w == (u32)8 && constDivisor64((IROperand*)n.ops().get((u32)1), &dC64))
            {
            u64 ad64 = dC64 < (i64)0 ? (u64)0 - (u64)dC64 : (u64)dC64;
            bool nonPow2 = ad64 >= (u64)2 && (ad64 & (ad64 - (u64)1)) != (u64)0;
            if (nonPow2 && !sgned && dC64 > (i64)0)
                {
                emitMagicUnsigned64(n, (u64)dC64, rem);
                return;
                }
            if (nonPow2 && sgned)
                {
                emitMagicSigned64(n, dC64, rem);
                return;
                }
            }
        i32 dC = (i32)0;
        if (w == (u32)4 && constDivisor((IROperand*)n.ops().get((u32)1), &dC))
            {
            u32 ad = (u32)(dC < (i32)0 ? -dC : dC);
            bool nonPow2 = ad >= (u32)2 && (ad & (ad - (u32)1)) != (u32)0;
            if (nonPow2 && !sgned)
                {
                emitMagicUnsigned(n, dC, rem);
                return;
                }
            if (nonPow2 && sgned)
                {
                emitMagicSigned(n, dC, rem);
                return;
                }
            }
        loadExt((IROperand*)n.ops().get((u32)0), (u8)'a', sgned, w);
        loadExt((IROperand*)n.ops().get((u32)1), (u8)'c', sgned, w);
        // The most negative value divided by -1 wraps (quotient = dividend,
        // remainder 0), where idiv would trap: a divisor of -1 negates
        // instead. A constant divisor other than -1 needs no check.
        bool isConst = false;
        i64 cv = (i64)0;
        if (sgned)
            {
            if (w == (u32)8)
                isConst = constDivisor64((IROperand*)n.ops().get((u32)1), &cv);
            else
                {
                i32 cv32 = (i32)0;
                isConst = constDivisor((IROperand*)n.ops().get((u32)1), &cv32);
                cv = (i64)cv32;
                }
            }
        if (sgned && isConst && cv == (i64)-1)
            {
            if (rem)
                _out.appendCString("\txor\tedx, edx\n");
            else
                _out.appendFormat("\tneg\t%s\n", reg((u8)'a', w).cString());
            store(rem ? (u8)'d' : (u8)'a', n.res());
            return;
            }
        u32 lbl = (u32)0;
        bool guard = sgned && !isConst;
        if (guard)
            {
            lbl = _arcLabel;
            _arcLabel = _arcLabel + (u32)1;
            _out.appendFormat("\tcmp\t%s, -1\n\tjne\t.L_sdiv_%lu\n", reg((u8)'c', w).cString(), lbl);
            if (rem)
                _out.appendCString("\txor\tedx, edx\n");
            else
                _out.appendFormat("\tneg\t%s\n", reg((u8)'a', w).cString());
            _out.appendFormat("\tjmp\t.L_sdivd_%lu\n.L_sdiv_%lu:\n", lbl, lbl);
            }
        if (sgned)
            _out.appendFormat("\t%s\n", w == (u32)8 ? "cqo" : "cdq");
        else
            _out.appendCString("\txor\tedx, edx\n");
        _out.appendFormat("\t%s\t%s\n", sgned ? "idiv" : "div", reg((u8)'c', w).cString());
        if (guard)
            _out.appendFormat(".L_sdivd_%lu:\n", lbl);
        store(rem ? (u8)'d' : (u8)'a', n.res());
        }

    static bool functionHasAsm(IRFunc* fn)
        {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                if (((IRInsn*)bb.insns().get(i)).isOp(opAsm))
                    return true;
            }
        return false;
        }

    // A >8-byte aggregate return travels through a hidden pointer rather than
    // in registers — the WIN64 threshold. System V returns up to 16 bytes in
    // rax:rdx; gating on the ABI keeps a System V frame from reserving a slot
    // an under-16-byte return never uses.
    bool returnsBigAgg(String* t)
        {
        return _win64 && isAggTy(t) && aggSize(layoutOf(t)) > (u32)8;
        }

    // System V: an aggregate over 16 bytes is MEMORY class — returned through
    // a hidden pointer in rdi (shifting the GP args right by one), which the
    // callee also hands back in rax. Before this predicate the port packed
    // EVERY aggregate into rax:rdx, so a 32-byte struct came back with its
    // last 16 bytes never written (hfa_struct_return).
    bool returnsSysVMemAgg(String* t)
        {
        return !_win64 && isAggTy(t) && aggSize(layoutOf(t)) > (u32)16;
        }

    // A large local array (pinned, 256 bytes or more, reached only through
    // AddrOf) starts on a 64-byte boundary: its slot has 64 bytes of slack
    // and its address is rounded up into it (emitAddrOf). rbp is only 16-
    // aligned, and where the stack lands moves from run to run, so a vector
    // loop's 64-byte loads straddled two cache lines in three runs of four:
    // array_sum ran 213 ms or 380, with 1.8 G loads split (2026-10-28, perf's
    // ls_misal_loads.ma64 on Zen 5). Not under -g, whose variable locations
    // name the slot itself.
    Map* alignedArrays(IRFunc* fn)
        {
        Map* out = new Map();
        for (u32 pi = (u32)0; pi < fn.pinned().count(); pi = pi + (u32)1)
            {
            IRPinned* pl = (IRPinned*)fn.pinned().get(pi);
            IRValue* v = pl.val();
            if (v == (IRValue*)0 || pl.srcName() != (String*)0 || !isAggTy(v.ty()))
                continue;
            if (aggSize(layoutOf(v.ty())) < (u32)256)
                continue;
            out.set((Hashable*)v, (Object*)v);
            }
        if (out.count() == (u32)0)
            return out;
        // Every use an AddrOf: anything else reads the slot itself.
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            alignedUses(out, bb.phis(), (IRInsn*)0);
            alignedUses(out, bb.insns(), (IRInsn*)0);
            if (bb.term() != (IRInsn*)0)
                alignedUses(out, (Array*)0, bb.term());
            }
        return out;
        }

    void alignedUses(Map* cand, Array* ins, IRInsn* one)
        {
        u32 n = ins != (Array*)0 ? ins.count() : (u32)1;
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            {
            IRInsn* x = ins != (Array*)0 ? (IRInsn*)ins.get(i) : one;
            if (x == (IRInsn*)0 || x.isOp(opAddrOf))
                continue;
            for (u32 k = (u32)0; k < x.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)x.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && cand.get((Hashable*)o.val()) != (Object*)0)
                    cand.remove((Hashable*)o.val());
                }
            }
        }

    void assignSlots(IRFunc* fn)
        {
        _slot = new Map();
        _aligned = alignedArrays(fn);
        u32 cur = (u32)0;
        // The stack canary: a frame with an aggregate or a taken address (what
        // a write can run along) keeps [rbp-8] for a guard word, between every
        // slot and the saved rbp and return address such a write reaches next.
        // Stored on entry, compared on every return.
        _canary = needsCanary(fn);
        if (_canary)
            cur = (u32)16;
        // PRINT order, not id order — mirrors the reference (bug 090). The
        // aggregates first (#35): the slots nearest the canary, so a write that
        // runs off the end of a local array meets the guard before any other
        // value, as GCC lays its arrays out. A frame with an aggregate always
        // has the canary; one without lays out as before.
        Array* order = fn.valuesInPrintOrder();
        for (u32 i = (u32)0; i < order.count() * (u32)2; i = i + (u32)1)
            {
            IRValue* v = (IRValue*)order.get(i % order.count());
            if (isMemTy(v.ty()) || isAggTy(v.ty()) != (i < order.count()))
                continue;
            u32 sz = slotSizeOf(v);
            if (_aligned.get((Hashable*)v) != (Object*)0)
                sz = sz + (u32)64;
            cur = cur + sz;
            // A slot of 16 bytes or more is 16-aligned (rbp is, after
            // `push rbp`; the slot starts at rbp-cur), so a 16-byte access to a
            // local array never straddles a cache line. Mirrors the arm64 frame.
            if (sz >= (u32)16)
                cur = (cur + (u32)15) & ~(u32)15;
            _slot.set((Hashable*)v, (Object*)Number.withU32(cur));
            }
        _frame = cur;
        }

    // Whether fn's frame has anything a write can run along: a pinned local,
    // an aggregate, or a value whose address is taken.
    static bool needsCanary(IRFunc* fn)
        {
        if (fn.pinned().count() > (u32)0)
            return true;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() != (IRValue*)0 && isAggTy(n.res().ty()))
                    return true;
                if (n.isOp(opAddrOf) && n.ops().count() > 0
                    && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_USE)
                    return true;
                }
            }
        return false;
        }

    u32 slotOf(IRValue* v)
        {
        if (v == (IRValue*)0)
            return (u32)0;
        Object* o = _slot.get((Hashable*)v);
        return o == (Object*)0 ? (u32)0 : ((Number*)o).asU32();
        }

    bool hasSlot(IRValue* v)
        {
        return v != (IRValue*)0 && _slot.get((Hashable*)v) != (Object*)0;
        }

    String* homeOf(IRValue* v)
        {
        if (_homing == (Homing*)0 || v == (IRValue*)0)
            return (String*)0;
        return _homing.homeOf(v.pid());
        }

    // ── Module data ──────────────────────────────────────────────────────
    void emitModuleData(IRModule* m)
        {
        String* rodata = new String();
        String* data = new String();
        String* bss = new String();
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)m.syms().get(i);
            if (sym.kind() == (u8)SYM_STRINGLIT)
                {
                // A table of 32-bit words (pack-native's decode tables)
                // starts on a 4-byte boundary.
                if (sym.attr(String.withCString("align4")))
                    rodata.appendCString("\t.p2align\t2\n");
                rodata.appendFormat("%s:\n", safeSym(sym.name()).cString());
                emitBytes(sym.bytes(), rodata);
                }
            else if (sym.kind() == (u8)SYM_DATAGLOBAL)
                {
                // An extern global is defined in ANOTHER module: reserving
                // storage here would give this one a second copy whose writes
                // never reach the other's.
                if (sym.isExtern())
                    continue;
                emitDataGlobal(sym, data, bss);
                }
            }
        // The lane order of emitVMulHi's AVX-512 merge: the high dword of
        // each even product (table 1), then of each odd one (table 2).
        if (_needMulHiIdx)
            {
            rodata.appendCString("\t.p2align\t6\n__xc_vmulhi_idx:\n");
            for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
                rodata.appendFormat("\t.long\t%u, %u\n", (u32)2 * i + (u32)1, (u32)2 * i + (u32)17);
            }
        String* vtbl = new String();
        emitVTables(m, vtbl);
        if (rodata.byteLength() > (u32)0)
            {
            _out.appendCString("\t.section .rodata\n");
            _out.append(rodata);
            }
        // The tables in one run, in their own section, between __xt_vtbl_lo
        // and __xt_vtbl_hi: the in-house linkers describe that run in the
        // image, for a checked build's vtable check.
        if (vtbl.byteLength() > (u32)0)
            {
            _out.appendCString(_win64 ? "\t.section\t.xtvt,\"dw\"\n" : "\t.section\txt_vtbl,\"aw\"\n");
            _out.appendCString("\t.p2align\t3\n__xt_vtbl_lo:\n");
            _out.append(vtbl);
            _out.appendCString("__xt_vtbl_hi:\n");
            }
        if (data.byteLength() > (u32)0)
            {
            _out.appendCString("\t.data\n");
            _out.append(data);
            }
        if (bss.byteLength() > (u32)0)
            {
            _out.appendCString("\t.bss\n");
            _out.append(bss);
            }
        // Load-time constructors: a table in .data between __xt_ctors_start
        // and __xt_ctors_end. The entry module always defines it, empty or
        // not, and crt-linux.s / crt-win64.s walk it before main. In an object
        // built without main the object writer makes the table the object's
        // .init_array (.CRT$XCU on win64), and the link adds every object's
        // entries to the program's table after its own, in link order. A
        // library hands its table to the program (libinit-linux.s) or runs it
        // when it loads (dllmain-win64.s). A module without main or
        // constructors defines nothing. Mirrors the reference.
        bool hasMain = false;
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            if (((IRFunc*)m.funcs().get(f)).name().equals(String.withCString("main")))
                hasMain = true;
        if (m.modinits().count() > (u32)0 || hasMain || _simdNames.count() > (u32)0)
            {
            _out.appendCString("\t.data\n\t.p2align 3\n\t.globl\t__xt_ctors_start\n__xt_ctors_start:\n");
            if (_simdNames.count() > (u32)0)
                _out.appendCString("\t.quad\t__xt_simd_init\n");
            for (u32 i = (u32)0; i < m.modinits().count(); i = i + (u32)1)
                _out.appendFormat("\t.quad\t%s\n", safeSym((String*)m.modinits().get(i)).cString());
            _out.appendCString("\t.globl\t__xt_ctors_end\n__xt_ctors_end:\n");
            }
        if (_win64)
            emitSharedTable(m);
        }

    // A win64 library's words for the standard-library state it shares with
    // other libraries (#1696). DLL imports name one DLL each, so the loader
    // merges nothing: the library loads the address of each such definition
    // from a word of its own (`__xcc_sh_<name>`), which starts out naming its
    // own copy. __xcc_sh_tab lists those words and the vtable words naming
    // that state (a count, then the word, the symbol's name and an addend), and
    // dllmain-win64.s points each at the copy the program uses before the
    // library's constructors run.
    Array* _shWords;

    void emitSharedTable(IRModule* m)
        {
        Array* names = new Array();
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)m.syms().get(i);
            if (sym.isExtern() || !sym.attr(String.withCString("interpose")))
                continue;
            if (sym.kind() == (u8)SYM_DATAGLOBAL || sym.kind() == (u8)SYM_VTABLE)
                names.add((Object*)sym.name());
            }
        if (names.count() == (u32)0 && _shWords.count() == (u32)0)
            return;
        _out.appendCString("\t.data\n\t.p2align 3\n");
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = safeSym((String*)names.get(i));
            _out.appendFormat("__xcc_sh_%s:\n\t.quad\t%s\n", nm.cString(), nm.cString());
            }
        _out.appendFormat("__xcc_sh_tab:\n\t.quad\t%lu\n", names.count() + _shWords.count());
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            _out.appendFormat("\t.quad\t__xcc_sh_%s, .Lxcc_shn%lu, 0\n", safeSym((String*)names.get(i)).cString(), i);
        for (u32 i = (u32)0; i < _shWords.count(); i = i + (u32)1)
            _out.appendFormat("\t.quad\t.Lxcc_shw%lu, .Lxcc_shn%lu, 0\n", i, names.count() + i);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            _out.appendFormat(".Lxcc_shn%lu:\n\t.asciz\t\"%s\"\n", i, safeSym((String*)names.get(i)).cString());
        for (u32 i = (u32)0; i < _shWords.count(); i = i + (u32)1)
            _out.appendFormat(".Lxcc_shn%lu:\n\t.asciz\t\"%s\"\n", names.count() + i, safeSym((String*)_shWords.get(i)).cString());
        }

    void emitDataGlobal(IRSymbol* sym, String* data, String* bss)
        {
        String* gt = sym.globalTy();
        Array* bytes = sym.bytes();
        // A numeric array the optimiser gave pages of its own (gpu-globals):
        // on a 16 KB boundary within its section, padded to whole 16 KB
        // pages, as it registered it.
        bool page = sym.attr(String.withCString("gpupage"));
        // A global instance (#641): a heap instance's header, magic and count,
        // before the label, which names the fields as a reference does. The
        // count is immortal: 0x40000000 is so far from 0 and from the teardown
        // marker 0x80000000 that no run's retains and releases reach either,
        // and retain and release stay as they are.
        if (sym.attr(String.withCString("instance")))
            {
            u32 isz = gt != (String*)0 ? fieldWidth(gt) : (u32)8;
            if (isz >= (u32)256)
                data.appendCString("\t.p2align\t6\n\t.zero\t56\n");
            else
                data.appendCString("\t.p2align\t3\n");
            // The header has a local label of its own, so the symbol before
            // it ends there and the global's ELF size (taken to the next
            // symbol) is the instance's alone.
            data.appendFormat("__xtc_gihdr_%s:\n\t.long\t0x58544F4E\n\t.long\t0x40000000\n", sym.name().cString());
            // A `static` global is the module's own: no `.globl` (#1635).
            if (!sym.attr(String.withCString("local")))
                {
                weakLine(sym, data);
                data.appendFormat("\t.globl\t%s\n", safeSym(sym.name()).cString());
                }
            data.appendFormat("%s:\n\t.zero\t%lu\n", safeSym(sym.name()).cString(), isz);
            return;
            }
        if (bytes != (Array*)0 && bytes.count() > (u32)0)
            {
            if (isAggTy(gt))
                bytes = relayAgg(bytes, layoutOf(gt));
            // A float global's initialiser arrives as 8 IEEE-double bits
            // whatever its declared width, so an F32 would otherwise keep the
            // double's low four (zero) bytes. A byte-list initialiser already
            // matches the slot size and bypasses this.
            else if (CgCommon.isFloatTy(gt) && bytes.count() != fieldWidth(gt))
                bytes = relayFloat(bytes, gt);
            // A file-scope global has EXTERNAL linkage in C — export it so
            // separate units share one definition. Local-only gave each unit
            // a private copy: on win64 every object's own stdlib state (class
            // statics, init guards), so code inlined in one object read state
            // another had never initialised (the split-built xcc.exe printed
            // "(null)" for every string). The PE linker keeps the first
            // definition, as ELF keeps one COMMON slot; a DLL exports it, and
            // a client imports it only when bound (`dllimport`). As the
            // reference. A `static` global is the module's own (#1635).
            if (!sym.attr(String.withCString("local")))
                {
                weakLine(sym, data);
                data.appendFormat("\t.globl\t%s\n", safeSym(sym.name()).cString());
                }
            // The image ends with the last element its initialiser gives; the
            // rest of the slot is one zero fill (#1509).
            // A scalar's image is already its whole width.
            u32 full = bytes.count();
            if (isAggTy(gt))
                full = layoutOf(gt) != (IRLayout*)0 ? aggExtent(layoutOf(gt)) : fieldWidth(gt);
            if (full < bytes.count())
                full = bytes.count();
            if (page)
                data.appendCString("\t.p2align\t14\n");
            // An array of 256 bytes or more starts on a cache line, so a vector
            // loop's 64-byte loads over it never split across two (2026-10-28:
            // a u32[1024] global sat 40 bytes into a line, every load split).
            else if (full >= (u32)256)
                data.appendCString("\t.p2align\t6\n");
            data.appendFormat("%s:\n", safeSym(sym.name()).cString());
            emitBytes(bytes, data);
            if (page)
                full = (full + (u32)16383) & ~(u32)16383;
            if (full > bytes.count())
                data.appendFormat("\t.zero\t%lu\n", full - bytes.count());
            return;
            }
        // Uninitialised, so zeroed BSS — sized with the RECOMPUTED native width,
        // not the front end's. A bare class-pointer global has front-end width
        // 0, which reserved one byte, and an 8-byte pointer store then clobbered
        // the next global — whose stale value faulted the ARC release before the
        // assignment.
        u64 sz = fieldWidth64(gt);
        if (sz == (u64)0)
            sz = (u64)1;
        if (page)
            sz = (sz + (u64)16383) & ~(u64)16383;
        if (_win64)
            {
            if (page)
                bss.appendCString("\t.p2align\t14\n");
            else if (sz >= (u64)256)
                bss.appendCString("\t.p2align\t6\n");
            // Shared by every object, as initialised data above; a `static`
            // global is the module's own (#1635).
            if (!sym.attr(String.withCString("local")))
                bss.appendFormat("\t.globl\t%s\n", safeSym(sym.name()).cString());
            bss.appendFormat("%s:\n\t.zero\t%llu\n", safeSym(sym.name()).cString(), sz);
            }
        else
            {
            // An UNINITIALISED file-scope global is a C tentative definition ->
            // a COMMON symbol, so separately-compiled units (and #used C
            // libraries) merge it to one slot. A local .bss def gave each unit a
            // PRIVATE copy (c2xc bug 36, cross-object variant).
            u32 al = page ? (u32)16384 : (sz >= (u64)256 ? (u32)64 : (sz >= (u64)8 ? (u32)8 : (sz >= (u64)4 ? (u32)4 : (sz >= (u64)2 ? (u32)2 : (u32)1))));
            // A library's standard-library state (`exported`) is named by
            // `.globl` too, which is what puts it in a .so's exports.
            if (sym.attr(String.withCString("exported")))
                {
                weakLine(sym, bss);
                bss.appendFormat("\t.globl\t%s\n", safeSym(sym.name()).cString());
                }
            bss.appendFormat("\t.comm\t%s, %llu, %lu\n", safeSym(sym.name()).cString(), sz, al);
            }
        }

    // `.weak` before a definition every library carrying it shares (#1696): a
    // library's copy of a standard-library file's state, which the loader
    // binds every image's uses of to one definition. The library reaches it
    // through its GOT and names it in data by a symbolic relocation.
    void weakLine(IRSymbol* sym, String* out)
        {
        if (!_win64 && sym.attr(String.withCString("interpose")))
            out.appendFormat("\t.weak\t%s\n", safeSym(sym.name()).cString());
        }

    // One 8-byte pointer per slot — host pointers are 8 bytes here.
    void emitVTables(IRModule* m, String* vtbl)
        {
        _shWords = new Array();
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)m.syms().get(i);
            if (sym.kind() != (u8)SYM_VTABLE)
                continue;
            // An imported class's vtable lives in ITS library; a second table at
            // a different address would break RTTI identity, which compares
            // vtable addresses.
            if (sym.isExtern())
                continue;
            String* nm = safeSym(sym.name());
            weakLine(sym, vtbl);
            vtbl.appendFormat("\t.globl\t%s\n\t.p2align 2\n%s:\n", nm.cString(), nm.cString());
            Array* e = sym.slots();
            if (e == (Array*)0 || e.count() == (u32)0)
                {
                vtbl.appendCString("\t.quad\t0\n");
                continue;
                }
            for (u32 k = (u32)0; k < e.count(); k = k + (u32)1)
                {
                String* entry = (String*)e.get(k);
                if (entry.byteLength() == (u32)0)
                    {
                    vtbl.appendCString("\t.quad\t0\n");
                    continue;
                    }
                // A conformance itable is (protoId, &table) pairs, and the id is
                // a literal VALUE, not a label.
                String* pfx = String.withCString("__protoid_");
                if (entry.hasPrefix(pfx))
                    vtbl.appendFormat("\t.quad\t%s\n", entry.substringFromByte(pfx.byteLength()).cString());
                // A word naming shared state (a parent's table) on win64: listed
                // for the DLL's entry point to point at the copy the program uses.
                else if (_win64 && symbolIsInterposed(entry))
                    {
                    vtbl.appendFormat(".Lxcc_shw%lu:\n\t.quad\t%s\n", _shWords.count(), safeSym(entry).cString());
                    _shWords.add((Object*)entry);
                    }
                else
                    vtbl.appendFormat("\t.quad\t%s\n", safeSym(entry).cString());
                }
            }
        }

    // Re-lay an aggregate image from the IR's widths into this target's. Both
    // are little-endian, so only the field OFFSETS move.
    Array* relayAgg(Array* src, IRLayout* l)
        {
        if (l == (IRLayout*)0)
            return src;
        u32 total = aggExtent(l);
        if (total == (u32)0)
            return src;
        // Only as far as the image goes: a short image's tail is the zero
        // fill the caller writes (#1509). The offsets are the same in both,
        // and a leaf can be wider here than in the image (8 bytes at most),
        // so nothing past the image's end plus 8 can be other than zero.
        if (total > src.count() + (u32)8)
            total = src.count() + (u32)8;
        Array* dst = new Array();
        for (u32 i = (u32)0; i < total; i = i + (u32)1)
            dst.add((Object*)Number.with((i32)0));
        relayInto(dst, (u32)0, src, (u32)0, l);
        return dst;
        }

    // The bytes an aggregate's image fills on this target. The DESTINATION
    // is addressed at the SAME recorded field offsets as the source (blewit
    // #5), and the extent is the full layout footprint, tail pad included,
    // matching the reference's relay.
    u32 aggExtent(IRLayout* l)
        {
        u32 total = l.size();
        if (l.isArray())
            {
            u32 a = l.elemCount() * fieldWidth(l.elemType());
            if (a > total) total = a;
            }
        for (u32 i = (u32)0; !l.isArray() && i < l.fieldCount(); i = i + (u32)1)
            {
            u32 fend = l.offsetAt(i) + fieldWidth(l.typeAt(i));
            if (fend > total)
                total = fend;
            }
        return total;
        }

    void relayInto(Array* dst, u32 dstOffset, Array* src, u32 srcOffset, IRLayout* l)
        {
        for (u32 i = (u32)0; i < l.fieldCount(); i = i + (u32)1)
            {
            String* t = l.typeAt(i);
            u32 srcOff = srcOffset + l.offsetAt(i);
            // Past the end of a short image: the rest is the zero tail.
            if (srcOff >= src.count())
                break;
            u32 cursor = dstOffset + l.offsetAt(i);
            u32 dstW = fieldWidth(t);
            if (isAggTy(t))
                {
                relayInto(dst, cursor, src, srcOff, layoutOf(t));
                continue;
                }
            // The image span to the next field includes any inter-field
            // padding; copy only the leaf's real width so pad never smears.
            u32 srcW = srcFieldWidth(l, i);
            u32 nb = srcW < dstW ? srcW : dstW;
            for (u32 b = (u32)0; b < nb; b = b + (u32)1)
                {
                if (srcOff + b >= src.count())
                    break; // a short image: zero tail
                if (cursor + b >= dst.count())
                    break;
                dst.set(cursor + b, src.get(srcOff + b));
                }
            }
        }

    static u32 srcFieldWidth(IRLayout* l, u32 idx)
        {
        u32 start = l.offsetAt(idx);
        u32 end = (idx + (u32)1 < l.fieldCount()) ? l.offsetAt(idx + (u32)1) : l.size();
        return end > start ? end - start : (u32)0;
        }

    Array* relayFloat(Array* src, String* ty)
        {
        if (IRType.is(ty, tyF64))
            {
            Array* dst = new Array();
            for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
                dst.add(i < src.count() ? src.get(i) : (Object*)Number.with((i32)0));
            return dst;
            }
        u32 bits = f32BitsOfLE(src);
        Array* dst = new Array();
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            dst.add((Object*)Number.with((i32)((bits >> ((u32)8 * i)) & (u32)$FF)));
        return dst;
        }

    // The IEEE single bits of a little-endian double image. Done on the bit
    // pattern so it round-trips exactly on a host without an f64 type.
    static u32 f32BitsOfLE(Array* b)
        {
        u32 hi = (u32)0;
        u32 lo = (u32)0;
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            {
            lo = lo | (byteAt(b, i) << ((u32)8 * i));
            hi = hi | (byteAt(b, i + (u32)4) << ((u32)8 * i));
            }
        u32 sign = (hi >> (u32)31) & (u32)1;
        u32 exp = (hi >> (u32)20) & (u32)$7FF;
        u32 mhi = hi & (u32)$F_FFFF;
        if (exp == (u32)0 && mhi == (u32)0 && lo == (u32)0)
            return sign << (u32)31;
        if (exp == (u32)$7FF)
            {
            u32 mq = (mhi != (u32)0 || lo != (u32)0) ? (u32)1 : (u32)0;
            return (sign << (u32)31) | (u32)$7F80_0000 | (mq << (u32)22);
            }
        i32 e = (i32)exp - (i32)1023 + (i32)127;
        if (e >= (i32)255)
            return (sign << (u32)31) | (u32)$7F80_0000;
        // A DENORMAL result (bug 576): the 53-bit significand 1.m shifted right
        // 30 - e places, rounded to nearest even. It was flushed to zero, so
        // `float f = 1e-40;` printed 0. Far below the smallest denormal it is 0.
        if (e <= (i32)0)
        {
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
        u32 m23 = (mhi << (u32)3) | (lo >> (u32)29);
        u32 rest = lo & (u32)$1FFF_FFFF;
        u32 half = (u32)$1000_0000;
        bool up = rest > half || (rest == half && (m23 & (u32)1) != (u32)0);
        if (up)
            {
            m23 = m23 + (u32)1;
            if (m23 > (u32)$7F_FFFF)
                {
                m23 = (u32)0;
                e = e + (i32)1;
                }
            if (e >= (i32)255)
                return (sign << (u32)31) | (u32)$7F80_0000;
            }
        return (sign << (u32)31) | ((u32)e << (u32)23) | m23;
        }

    static u32 byteAt(Array* b, u32 i)
        {
        return i < b.count() ? ((Number*)b.get(i)).asU32() : (u32)0;
        }

    // Eight bytes to a line, as the reference does.
    void emitBytes(Array* bytes, String* into)
        {
        if (bytes == (Array*)0)
            return;
        u32 i = (u32)0;
        while (i < bytes.count())
            {
            into.appendCString("\t.byte\t");
            for (u32 j = i; j < bytes.count() && j < i + (u32)8; j = j + (u32)1)
                {
                if (j > i)
                    into.appendCString(", ");
                into.appendFormat("%lu", ((Number*)bytes.get(j)).asU32());
                }
            into.appendCString("\n");
            i = i + (u32)8;
            }
        }
    }
