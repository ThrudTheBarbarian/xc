// LowerParMetal.xc — a `par` kernel as Metal source (par-blocks.md §6).
// One of the files class Lower is split into (2026-11-02), so the split
// build compiles the lowering side by side; Lower.xc says how they layer.


#import "Foundation.xc"
#import <Node>
#import "NodeDefs.xc"
#import <Types>
#import <Vtable>
#import <Ir>
#import "IrDefs.xc"
#import <FloatEncoding>
#import <ParSpirv>
#import "ParSpirvDefs.xc"
#import <ParWgsl>
#import <Overload>
#import "Process.xc"
#import <OptBase>
#import <Opt>
#import "OptDefs.xc"
#import <IrParse>
#import <LowerBase>
#import <LowerParCommon>
#import <LowerParPtx>

    class Lower (ParMetal)
    {
    // A float to an integer, saturating (LANGUAGE-SPEC 3.1): NaN 0 (tested
    // by its bits, which fast math cannot fold away), the low end by max, and
    // the high end by min where the type's maximum is a float (8 and 16
    // bits); wider, by min to the largest float below the end and a select of
    // the maximum from the end up. No out-of-range value is ever converted.
    // select() serves both scalars and the vectorised body's lanes. As the
    // reference.
    final String* mslFpToInt(String* rt, String* a, bool sgn)
        {
        String* R = self.mslScalar(rt);
        bool v2 = _mVecW == (u32)2;
        string F = v2 ? "float2" : "float";
        string U = v2 ? "uint2" : "uint";
        u32 w = IRType.bytes(rt);
        string lo = sgn ? (w == (u32)1 ? "-128.0" : w == (u32)2 ? "-32768.0" : w == (u32)4 ? "-2147483648.0" : "-9223372036854775808.0") : "0.0";
        String* t = String.withFormat("max(select(%s, %s(0.0), (as_type<%s>(%s) & 0x7fffffffu) > 0x7f800000u), %s(%s))",
                                      a.cString(), F, U, a.cString(), F, lo);
        if (w <= (u32)2)
            {
            string hi = sgn ? (w == (u32)1 ? "127.0" : "32767.0") : (w == (u32)1 ? "255.0" : "65535.0");
            return String.withFormat("%s(min(%s, %s(%s)))", R.cString(), t.cString(), F, hi);
            }
        string hm = sgn ? (w == (u32)4 ? "2147483520.0" : "9223371487098961920.0") : (w == (u32)4 ? "4294967040.0" : "18446742974197923840.0");
        string he = sgn ? (w == (u32)4 ? "2147483648.0" : "9223372036854775808.0") : (w == (u32)4 ? "4294967296.0" : "18446744073709551616.0");
        string mx = sgn ? (w == (u32)4 ? "0x7fffffff" : "0x7fffffffffffffff") : (w == (u32)4 ? "0xffffffffu" : "0xffffffffffffffffu");
        return String.withFormat("select(%s(min(%s, %s(%s))), %s(%s), %s >= %s(%s))",
                                 R.cString(), t.cString(), F, hm, R.cString(), mx, a.cString(), F, he);
        }

    final String* mslSigned(String* t)
        {
        String* b = (String*)0;
        if (IRType.is(t, tyI8) || IRType.is(t, tyU8)) b = String.withCString("char");
        else if (IRType.is(t, tyI16) || IRType.is(t, tyU16)) b = String.withCString("short");
        else if (IRType.is(t, tyI32) || IRType.is(t, tyU32)) b = String.withCString("int");
        else if (IRType.is(t, tyI64) || IRType.is(t, tyU64)) b = String.withCString("long");
        else return self.mslScalar(t);
        if (_mVecW == (u32)2) b.appendCString("2");
        return b;
        }
    final bool mslSignedInt(String* t)
        {
        return IRType.is(t, tyI8) || IRType.is(t, tyI16)
            || IRType.is(t, tyI32) || IRType.is(t, tyI64);
        }
    final String* mslUnsigned(String* t)
        {
        String* b = (String*)0;
        if (IRType.is(t, tyI8) || IRType.is(t, tyU8)) b = String.withCString("uchar");
        else if (IRType.is(t, tyI16) || IRType.is(t, tyU16)) b = String.withCString("ushort");
        else if (IRType.is(t, tyI32) || IRType.is(t, tyU32)) b = String.withCString("uint");
        else if (IRType.is(t, tyI64) || IRType.is(t, tyU64)) b = String.withCString("ulong");
        else return self.mslScalar(t);
        if (_mVecW == (u32)2) b.appendCString("2");
        return b;
        }
    // An operand as an MSL expression.
    final String* mslExpr(IROperand* op, String* want)
        {
        if (op.kind() == (u8)OPK_USE)
            return self.mslName(op.val());
        if (op.kind() == (u8)OPK_IMMI)
            {
            String* t = want != (String*)0 ? self.mslScalar(want) : String.withCString("long");
            if (t == (String*)0) return (String*)0;
            if (want != (String*)0 && IRType.is(want, tyBool))
                return String.withCString(op.imm() != (i64)0 ? "true" : "false");
            String* s = String.withString(t);
            s.appendCString("(");
            s.append(String.withI64(op.imm()));
            s.appendCString("L)");
            return s;
            }
        if (op.kind() == (u8)OPK_IMMF)
            {
            if (want == (String*)0 || !IRType.is(want, tyF32)) return (String*)0;
            u64 raw = (u64)0;
            String* h = op.fpHex();
            for (u32 i = (u32)0; i < h.byteLength(); i = i + (u32)1)
                {
                u8 c = h.byteAt(i);
                u64 d = c >= (u8)'a' ? (u64)(c - (u8)'a' + (u8)10) : c >= (u8)'A' ? (u64)(c - (u8)'A' + (u8)10) : (u64)(c - (u8)'0');
                raw = (raw << (u64)4) | d;
                }
            double dv = *(double*)(pointer)&raw;
            float fv = (float)dv;
            u32 bits = *(u32*)(pointer)&fv;
            String* s = String.withCString("as_type<float>(0x");
            for (i32 sh = (i32)28; sh >= (i32)0; sh = sh - (i32)4)
                {
                u32 d = (bits >> (u32)sh) & (u32)15;
                s.appendByte(d < (u32)10 ? (u8)((u32)'0' + d) : (u8)((u32)'a' + d - (u32)10));
                }
            s.appendCString("u)");
            return s;
            }
        return (String*)0;
        }
    final String* mslPtrType(String* t, String* space)
        {
        if (!self.mslIsPtr(t)) return (String*)0;
        String* inner = self.mslScalar(mslPointee(t));
        if (inner == (String*)0) return (String*)0;
        String* s = mslSpaceName(space);
        s.appendCString(" ");
        s.append(inner);
        s.appendCString("*");
        return s;
        }
    // How a pointer's address space is spelt: device, constant, else thread.
    final String* mslSpaceName(String* space)
        {
        if (space != (String*)0 && space.equals(String.withCString("device")))
            return String.withString(space);
        if (space != (String*)0 && (space.equals(String.withCString("constant")) || space.equals(String.withCString("table"))))
            return String.withCString("constant");
        return String.withCString("thread");
        }
    // A finite float's exact C hex literal, as `0x1.99999ap-4f` (six fraction
    // digits: all 24 bits, no rounding), `0x0.<6>p-126f` for a subnormal and
    // `0x0p+0f` for zero; the sign first. As the reference's mslHexFloat.
    final String* mslHexFloat(u32 u)
        {
        String* s = new String();
        if ((u & (u32)0x80000000) != (u32)0) s.appendCString("-");
        u32 e = (u >> (u32)23) & (u32)0xff;
        u32 f = (u << (u32)1) & (u32)0xffffff;   // the 24-bit significand below its leading 1
        if (e == (u32)0 && f == (u32)0) { s.appendCString("0x0p+0"); return s; }
        if (e == (u32)0)
            {
            s.appendCString("0x0.");
            s.append(self.ptxHex((u64)f, (i32)6));
            s.appendCString("p-126");
            return s;
            }
        s.appendCString("0x1.");
        s.append(self.ptxHex((u64)f, (i32)6));
        s.appendCString("p");
        i32 ex = (i32)e - (i32)127;
        if (ex >= (i32)0) s.appendCString("+");
        s.append(String.withI32(ex));
        return s;
        }
    // A read-only table's declaration: `constant <type> tbl_<ti>[<count>] =
    // {...};`, its values from the symbol's static initialiser.
    final String* mslTableDecl(String* name, u32 ti)
        {
        IRSymbol* gs = self.mslSymNamed(name);
        if (gs == (IRSymbol*)0) return (String*)0;
        IRLayout* l = self.mslLayoutOf(gs.dataType());
        if (l == (IRLayout*)0 || !l.isArray() || !mslTableElem(l.elemType())) return (String*)0;
        String* et = l.elemType();
        String* tn = self.mslScalar(et);
        if (tn == (String*)0) return (String*)0;
        u32 ew = self.gpuBytes(et);
        u64 count = l.elemCount64();
        String* out = String.withFormat("constant %s tbl_%u[%llu] = {", tn.cString(), ti, count);
        for (u64 k = (u64)0; k < count; k = k + (u64)1)
            {
            u64 bits = self.mslTableBits(gs, k, ew);
            u32 u = (u32)bits;
            String* lit = (String*)0;
            if (IRType.is(et, tyI8)) lit = String.withI64((i64)(i8)u);
            else if (IRType.is(et, tyI16)) lit = String.withI64((i64)(i16)u);
            else if (IRType.is(et, tyI32)) lit = String.withI64((i64)(i32)u);
            else if (IRType.is(et, tyU8)) lit = String.withU32((u32)(u8)u);
            else if (IRType.is(et, tyU16)) lit = String.withU32((u32)(u16)u);
            else if (IRType.is(et, tyU32)) { lit = String.withU32(u); lit.appendCString("u"); }
            else if (IRType.is(et, tyI64))
                {
                if (bits == (u64)0x8000000000000000)
                    lit = String.withCString("(-9223372036854775807LL - 1LL)");
                else
                    {
                    lit = String.withI64((i64)bits);
                    lit.appendCString("LL");
                    }
                }
            else if (IRType.is(et, tyU64)) lit = String.withFormat("%lluULL", bits);
            else if (IRType.is(et, tyF32))
                {
                if (((u >> (u32)23) & (u32)0xff) == (u32)0xff) return (String*)0; // infinity or NaN: keep it on the CPU
                lit = self.mslHexFloat(u); lit.appendCString("f");
                }
            else return (String*)0;
            if (k > (u64)0) out.appendCString(", ");
            out.append(lit);
            }
        out.appendCString("};\n");
        return out;
        }
    final String* mslDecl(IRValue* v)
        {
        String* t = v.ty();
        if (IRType.is(t, tyMem)) return String.withCString("");
        if (mslIsPtr(t))
            {
            String* pt = mslPtrType(t, (String*)_mSpace.get((Hashable*)self.mslKey(v)));
            if (pt == (String*)0) return String.withCString("");
            String* s = String.withCString("    ");
            s.append(pt); s.appendCString(" "); s.append(self.mslName(v)); s.appendCString(" = 0;\n");
            return s;
            }
        String* n = self.mslScalar(t);
        if (n == (String*)0)
            {
            self.parBecause(String.withCString(IRType.is(t, tyF64) ? "it uses double, which Apple GPUs do not have" : "it uses a value its GPU version cannot hold yet"));
            _mFailed = true;
            return String.withCString("");
            }
        String* s = String.withCString("    ");
        s.append(n); s.appendCString(" "); s.append(self.mslName(v)); s.appendCString(" = "); s.append(n); s.appendCString("(0);\n");
        return s;
        }
    // The MSL type a value is declared with ("uint", "device uint*").
    final String* mslDeclType(IRValue* v)
        {
        if (mslIsPtr(v.ty())) return mslPtrType(v.ty(), (String*)_mSpace.get((Hashable*)self.mslKey(v)));
        return self.mslScalar(v.ty());
        }
    // Assign the phis of `target` for the edge from `from`, as a parallel copy.
    final String* mslEdge(IRBlock* from, IRBlock* target, string ind)
        {
        String* s = mslCopies(from, target, ind);
        s.appendCString(ind); s.appendCString("pc = ");
        String* ci = (String*)_mBlk.get((Hashable*)target.name());
        s.append(ci != (String*)0 ? ci : String.withCString("0"));
        s.appendCString("; continue;\n");
        return s;
        }
    // The phi copies for the edge from -> target, in their own braces (so two
    // edges' temporaries never share a scope); "" when target has no phis.
    final String* mslCopies(IRBlock* from, IRBlock* target, string ind)
        {
        String* s = String.withCString("");
        Array* tmps = new Array();
        u32 n = (u32)0;
        for (u32 i = (u32)0; i < target.phis().count(); i = i + (u32)1)
            {
            IRInsn* ph = (IRInsn*)target.phis().get(i);
            if (ph.res() == (IRValue*)0 || IRType.is(ph.res().ty(), tyMem)) continue;
            IROperand* inc = (IROperand*)0;
            for (u32 k = (u32)0; k + (u32)1 < ph.ops().count(); k = k + (u32)2)
                if (((IROperand*)ph.ops().get(k)).blk() == from)
                    inc = (IROperand*)ph.ops().get(k + (u32)1);
            if (inc == (IROperand*)0) { _mFailed = true; return String.withCString(""); }
            String* e = mslExpr(inc, ph.res().ty());
            String* ty = mslDeclType(ph.res());
            if (e == (String*)0 || ty == (String*)0) { _mFailed = true; return String.withCString(""); }
            s.appendCString(ind); s.append(ty); s.appendCString(" t"); s.append(String.withU32(n)); s.appendCString(" = "); s.append(e); s.appendCString(";\n");
            String* a = String.withCString(ind);
            a.append(self.mslName(ph.res())); a.appendCString(" = t"); a.append(String.withU32(n)); a.appendCString(";\n");
            tmps.add((Object*)a);
            n = n + (u32)1;
            }
        for (u32 i = (u32)0; i < tmps.count(); i = i + (u32)1)
            s.append((String*)tmps.get(i));
        if (n == (u32)0) return String.withCString("");
        String* w = String.withCString(ind);
        w.appendCString("{\n"); w.append(s); w.appendCString(ind); w.appendCString("}\n");
        return w;
        }
    final String* sIndent(String* ind)
        {
        String* s = String.withString(ind);
        s.appendCString("    ");
        return s;
        }
    final bool sJump(u32 u, u32 v, i64 h, i64 e, i64 f, String* ind, String* out)
        {
        out.append(mslCopies((IRBlock*)_sFn.blocks().get(u), (IRBlock*)_sFn.blocks().get(v), ind.cString()));
        if ((i64)v == h) { out.append(ind); out.appendCString("continue;\n"); return true; }
        if ((i64)v == e) { out.append(ind); out.appendCString("break;\n"); return true; }
        if ((i64)v == f) return true;
        if (sIsHeader(v)) return sEmitLoop(v, e, f, h, ind, out);
        if (((Number*)_sFwd.get(v)).asU32() != (u32)1) return false;
        return sEmitBlock(v, h, e, f, ind, out);
        }
    final bool sEmitLoop(u32 x, i64 oe, i64 of, i64 oh, String* ind, String* out)
        {
        if (((Number*)_sFwd.get(x)).asU32() != (u32)1) return false;
        u32 ex = (u32)((Number*)_sExit.get((Hashable*)self.sKey(x))).asI64();
        if (oh >= (i64)0 && !self.sInLoop(oh, ex) && (i64)ex != oe && (i64)ex != of) return false;
        out.append(ind); out.appendCString("while (true) {\n");
        if (!sEmitBlock(x, (i64)x, (i64)ex, (i64)-1, sIndent(ind), out)) return false;
        out.append(ind); out.appendCString("}\n");
        if ((i64)ex == of) return true;
        if ((i64)ex == oh) { out.append(ind); out.appendCString("continue;\n"); return true; }
        if ((i64)ex == oe) { out.append(ind); out.appendCString("break;\n"); return true; }
        if (sIsHeader(ex)) return false;
        return sEmitBlock(ex, oh, oe, of, ind, out);
        }
    final bool sEmitBlock(u32 x, i64 h, i64 e, i64 f, String* ind, String* out)
        {
        IRBlock* b = (IRBlock*)_sFn.blocks().get(x);
        for (u32 i = (u32)0; i < b.insns().count(); i = i + (u32)1)
            {
            String* st = mslStatement((IRInsn*)b.insns().get(i));
            if (st == (String*)0) { self.parBecause(parWhyFor((IRInsn*)b.insns().get(i), false)); return false; }
            if (st.byteLength() > (u32)0) { out.append(ind); out.append(st); out.appendCString("\n"); }
            }
        IRInsn* t = b.term();
        if (t.isOp(opReturn))
            {
            if (_mHelper)
                {
                IROperand* rv = t.ops().count() > (u32)0 ? (IROperand*)t.ops().get((u32)0) : (IROperand*)0;
                String* rvt = rv != (IROperand*)0 ? self.mslTypeOf(rv) : (String*)0;
                if (rvt != (String*)0 && !IRType.is(rvt, tyMem))
                    {
                    String* ex = mslExpr(rv, rvt);
                    if (ex == (String*)0) return false;
                    out.append(ind); out.appendCString("return "); out.append(ex); out.appendCString(";\n");
                    }
                else
                    { out.append(ind); out.appendCString("return;\n"); }
                return true;
                }
            // The kernel's work ends: leave the do/while(false) around the
            // body, which only works from outside any loop.
            if (h >= (i64)0) return false;
            out.append(ind); out.appendCString("break;\n");
            return true;
            }
        if (t.isOp(opBranch))
            return sJump(x, self.sIndexOf(((IROperand*)t.ops().get((u32)0)).blk()), h, e, f, ind, out);
        // CondBranch: if/else that rejoin at x's immediate post-dominator.
        u32 n = _sFn.blocks().count();
        i64 j = ((Number*)_sIpdom.get(x)).asI64();
        if (j < (i64)0) return false;
        i64 join = j == (i64)n ? f : j;
        if (join >= (i64)0 && join != h && join != e && join != f)
            if (h >= (i64)0 && !self.sInLoop(h, (u32)join)) return false;
        String* c = mslExpr((IROperand*)t.ops().get((u32)0), (String*)0);
        if (c == (String*)0) return false;
        String* in2 = sIndent(ind);
        out.append(ind); out.appendCString("if ("); out.append(c); out.appendCString(") {\n");
        if (!sJump(x, self.sIndexOf(((IROperand*)t.ops().get((u32)1)).blk()), h, e, join, in2, out)) return false;
        out.append(ind); out.appendCString("} else {\n");
        if (!sJump(x, self.sIndexOf(((IROperand*)t.ops().get((u32)2)).blk()), h, e, join, in2, out)) return false;
        out.append(ind); out.appendCString("}\n");
        if (join < (i64)0 || join == f) return true;
        if (join == h) { out.append(ind); out.appendCString("continue;\n"); return true; }
        if (join == e) { out.append(ind); out.appendCString("break;\n"); return true; }
        if (sIsHeader((u32)join)) return sEmitLoop((u32)join, e, f, h, ind, out);
        return sEmitBlock((u32)join, h, e, f, ind, out);
        }
    // The structured body, or 0 (then the dispatch loop prints it).
    final String* sStructured(IRFunc* f, string ind)
        {
        if (!self.sPlan(f)) return (String*)0;
        String* out = String.withCString("");
        String* in0 = String.withCString(ind);
        bool ok = self.sIsHeader((u32)0) ? sEmitLoop((u32)0, (i64)-1, (i64)-1, (i64)-1, in0, out)
                                    : sEmitBlock((u32)0, (i64)-1, (i64)-1, (i64)-1, in0, out);
        if (!ok || _mFailed) return (String*)0;
        return out;
        }

    // An operand's integer constant (an immediate, or a Use of a Const), or -1.
    final i64 mslPackConst(IROperand* o)
        {
        if (o.kind() == (u8)OPK_IMMI)
            return o.imm();
        IRInsn* d = self.mslDefOf(o);
        if (d != (IRInsn*)0 && d.isOp(opConst) && d.ops().count() > (u32)0
            && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_IMMI)
            return ((IROperand*)d.ops().get((u32)0)).imm();
        return (i64)-1;
        }
    // The name a function of the program prints under, printed once before
    // the kernel (the subset check has walked it), or 0 with the reason. As
    // the reference's helperNamed:.
    final String* mslHelperNamed(String* callee)
        {
        IRFunc* target = (IRFunc*)0;
        for (u32 q = (u32)0; q < _m.funcs().count(); q = q + (u32)1)
            if (((IRFunc*)_m.funcs().get(q)).name().equals(callee))
                target = (IRFunc*)_m.funcs().get(q);
        if (target == (IRFunc*)0) return (String*)0;
        String* fn = String.withCString("h_");
        for (u32 q = (u32)0; q < callee.byteLength(); q = q + (u32)1)
            fn.appendByte(callee.byteAt(q) == (u8)'$' ? (u8)'_' : callee.byteAt(q));
        if (_mHelperNames.get((Hashable*)callee) == (Object*)0)
            {
            _mHelperNames.set((Hashable*)callee, (Object*)callee);
            String* text = mslHelper(target, fn);
            if (text == (String*)0) { self.parBecause(parCallFailed(callee, _mHelperWhy)); return (String*)0; }
            _mHelperText.add((Object*)text);
            }
        return fn;
        }
    // A float operation of a block that keeps subnormals (_mSubn): its
    // ParSoftFloat.xc routine, or 0 with the reason. As the reference.
    final String* mslSoftFloat(string routine)
        {
        String* fn = mslHelperNamed(String.withCString(routine));
        if (fn == (String*)0)
            self.parBecause(String.withCString("it computes in bf16 or another pack whose values reach below float's normal range, and its GPU version has no float arithmetic that keeps them"));
        return fn;
        }
    final String* mslCat3(String* a, string op, String* b)
        {
        String* s = String.withString(a); s.appendCString(op); s.append(b); return s;
        }
    // Two operands that name the same value or the same immediate.
    static bool mslSameOperand(IROperand* a, IROperand* b)
        {
        if (a.kind() != b.kind())
            return false;
        if (a.kind() == (u8)OPK_USE)
            return a.val() == b.val();
        if (a.kind() == (u8)OPK_IMMI)
            return a.imm() == b.imm();
        return false;
        }

    // Whether b is (w - a) & (w - 1): the other half of a w-bit rotate.
    final bool mslRotateComplement(IROperand* a, IROperand* b, u32 w)
        {
        IRInsn* m = self.mslDefOf(b);
        if (m == (IRInsn*)0 || !m.isOp(opAnd) || m.ops().count() < (u32)2)
            return false;
        IROperand* sub = (IROperand*)m.ops().get((u32)0);
        IROperand* mask = (IROperand*)m.ops().get((u32)1);
        if (self.mslPackConst(mask) != (i64)(w - (u32)1))
            {
            sub = (IROperand*)m.ops().get((u32)1);
            mask = (IROperand*)m.ops().get((u32)0);
            if (self.mslPackConst(mask) != (i64)(w - (u32)1))
                return false;
            }
        IRInsn* d = self.mslDefOf(sub);
        if (d == (IRInsn*)0 || !d.isOp(opSub) || d.ops().count() < (u32)2)
            return false;
        return self.mslPackConst((IROperand*)d.ops().get((u32)0)) == (i64)w
            && Lower.mslSameOperand((IROperand*)d.ops().get((u32)1), a);
        }

    // x >> s | x << ((w - s) & (w - 1)), or the same with the shifts the
    // other way round, on an unsigned 8- to 64-bit value: rotate(x, k), k the
    // left shift's amount. Metal's shader compiler stops with an internal
    // error on the shifts for some 16-bit values (#1497); its rotate does not.
    final String* mslRotate(IRInsn* ip, String* t, String* n)
        {
        u32 w = IRType.is(t, tyU8) ? (u32)8 : IRType.is(t, tyU16) ? (u32)16
              : IRType.is(t, tyU32) ? (u32)32 : IRType.is(t, tyU64) ? (u32)64 : (u32)0;
        if (w == (u32)0 || ip.ops().count() < (u32)2)
            return (String*)0;
        IRInsn* d0 = self.mslDefOf((IROperand*)ip.ops().get((u32)0));
        IRInsn* d1 = self.mslDefOf((IROperand*)ip.ops().get((u32)1));
        if (d0 == (IRInsn*)0 || d1 == (IRInsn*)0)
            return (String*)0;
        IRInsn* sr = d0.isOp(opLShr) ? d0 : (d1.isOp(opLShr) ? d1 : (IRInsn*)0);
        IRInsn* sl = d0.isOp(opShl) ? d0 : (d1.isOp(opShl) ? d1 : (IRInsn*)0);
        if (sr == (IRInsn*)0 || sl == (IRInsn*)0 || sr.ops().count() < (u32)2 || sl.ops().count() < (u32)2)
            return (String*)0;
        if (sr.res() == (IRValue*)0 || sl.res() == (IRValue*)0 || !sr.res().ty().equals(t) || !sl.res().ty().equals(t))
            return (String*)0;
        if (!Lower.mslSameOperand((IROperand*)sr.ops().get((u32)0), (IROperand*)sl.ops().get((u32)0)))
            return (String*)0;
        IROperand* rs = (IROperand*)sr.ops().get((u32)1);
        IROperand* ls = (IROperand*)sl.ops().get((u32)1);
        if (!self.mslRotateComplement(rs, ls, w) && !self.mslRotateComplement(ls, rs, w))
            return (String*)0;
        String* x = mslExpr((IROperand*)sl.ops().get((u32)0), t);
        String* k = mslExpr(ls, t);
        if (x == (String*)0 || k == (String*)0)
            return (String*)0;
        String* e = String.withString(n);
        e.appendCString("(rotate("); e.append(n); e.appendCString("("); e.append(x);
        e.appendCString("), "); e.append(n); e.appendCString("("); e.append(k); e.appendCString(")))");
        return e;
        }

    final String* mslBinary(IRInsn* ip)
        {
        String* t = ip.res().ty();
        String* a = mslExpr((IROperand*)ip.ops().get((u32)0), t);
        String* b = mslExpr((IROperand*)ip.ops().get((u32)1), t);
        if (a == (String*)0 || b == (String*)0) return (String*)0;
        String* n = self.mslScalar(t);
        u16 oc = ip.opc();
        if (oc == opOr)
            {
            String* rot = self.mslRotate(ip, t, n);
            if (rot != (String*)0) return rot;
            }
        if (_mSubn && IRType.is(t, tyF32) && (oc == opFAdd || oc == opFSub || oc == opFMul || oc == opFDiv))
            {
            String* fn = mslSoftFloat(oc == opFAdd ? "xcFaddRn" : oc == opFSub ? "xcFsubRn" : oc == opFMul ? "xcFmulRn" : "xcFdivRn");
            if (fn == (String*)0) return (String*)0;
            String* e = String.withString(fn); e.appendCString("("); e.append(a); e.appendCString(", "); e.append(b); e.appendCString(")");
            return e;
            }
        // A 32- or 64-bit unsigned division by a value that is not a
        // constant halves the dividend first and corrects the quotient by one
        // (Metal's compiler divides a constant from 0xFFFFFF80 to 0xFFFFFFFF
        // wrongly, #918). As the reference.
        bool wide = IRType.is(t, tyI32) || IRType.is(t, tyU32) || IRType.is(t, tyI64) || IRType.is(t, tyU64);
        if ((oc == opUDiv || oc == opURem) && wide && self.mslPackConst((IROperand*)ip.ops().get((u32)1)) == (i64)-1)
            {
            String* u = mslUnsigned(t);
            String* ua = String.withString(u); ua.appendCString("("); ua.append(a); ua.appendCString(")");
            String* ub = String.withString(u); ub.appendCString("("); ub.append(b); ub.appendCString(")");
            String* q = String.withCString("((("); q.append(ua); q.appendCString(" >> 1) / "); q.append(ub); q.appendCString(") << 1)");
            String* rm = String.withCString("("); rm.append(ua); rm.appendCString(" - "); rm.append(q); rm.appendCString(" * "); rm.append(ub); rm.appendCString(")");
            String* e = String.withString(n); e.appendCString("(");
            if (oc == opUDiv)
                { e.append(q); e.appendCString(" + "); e.append(u); e.appendCString("("); e.append(rm); e.appendCString(" >= "); e.append(ub); e.appendCString("))"); }
            else
                { e.append(rm); e.appendCString(" - "); e.append(u); e.appendCString("("); e.append(rm); e.appendCString(" >= "); e.append(ub); e.appendCString(") * "); e.append(ub); e.appendCString(")"); }
            return e;
            }
        String* sym = (String*)0;
        String* ca = (String*)0;   // the cast both operands take, if any
        bool castLeftOnly = false;
        if (oc == opAdd || oc == opFAdd) sym = String.withCString(" + ");
        else if (oc == opSub || oc == opFSub) sym = String.withCString(" - ");
        else if (oc == opMul || oc == opFMul) sym = String.withCString(" * ");
        else if (oc == opFDiv) sym = String.withCString(" / ");
        else if (oc == opUDiv) { sym = String.withCString(" / "); ca = mslUnsigned(t); }
        else if (oc == opURem) { sym = String.withCString(" % "); ca = mslUnsigned(t); }
        else if (oc == opSDiv) { sym = String.withCString(" / "); ca = mslSigned(t); }
        else if (oc == opSRem) { sym = String.withCString(" % "); ca = mslSigned(t); }
        else if (oc == opAnd) sym = String.withCString(" & ");
        else if (oc == opOr) sym = String.withCString(" | ");
        else if (oc == opXor) sym = String.withCString(" ^ ");
        else if (oc == opShl) sym = String.withCString(" << ");
        else if (oc == opLShr) { sym = String.withCString(" >> "); ca = mslUnsigned(t); castLeftOnly = true; }
        else if (oc == opAShr) { sym = String.withCString(" >> "); ca = mslSigned(t); castLeftOnly = true; }
        if (sym == (String*)0) return (String*)0;
        // The most negative value divided by -1 wraps: the quotient is the
        // dividend and the remainder 0. MSL leaves it undefined, so the
        // division never sees -1: it divides by 1 instead, and the quotient
        // is then the negation, done unsigned. select, not ?:, serves vectors.
        if (oc == opSDiv || oc == opSRem)
            {
            String* cb = String.withString(ca); cb.appendCString("("); cb.append(b); cb.appendCString(")");
            String* m1 = String.withString(cb); m1.appendCString(" == "); m1.append(ca); m1.appendCString("(-1)");
            String* e = String.withString(n);
            e.appendCString("(");
            // The quotient is cast back to its type: short / short is an int,
            // and select's operands must agree.
            if (oc == opSDiv) e.appendCString("select(");
            e.append(ca); e.appendCString("(");
            e.append(ca); e.appendCString("("); e.append(a); e.appendCString(")");
            e.append(sym);
            e.appendCString("select("); e.append(cb); e.appendCString(", "); e.append(ca); e.appendCString("(1), ");
            e.append(m1); e.appendCString("))");
            if (oc == opSDiv)
                {
                String* u = mslUnsigned(t);
                e.appendCString(", "); e.append(ca); e.appendCString("(");
                e.append(u); e.appendCString("(0) - "); e.append(u); e.appendCString("("); e.append(a); e.appendCString(")), ");
                e.append(m1); e.appendCString(")");
                }
            e.appendCString(")");
            return e;
            }
        // Signed overflow is undefined in MSL (as in C++): a signed + - * <<
        // is done in the unsigned type, which wraps, and converted back.
        if (ca == (String*)0 && mslSignedInt(t) && (oc == opAdd || oc == opSub
                || oc == opMul || oc == opShl))
            { ca = mslUnsigned(t); castLeftOnly = oc == opShl; }
        String* s = String.withString(n);
        s.appendCString("(");
        if (ca != (String*)0) { s.append(ca); s.appendCString("("); s.append(a); s.appendCString(")"); }
        else s.append(a);
        s.append(sym);
        if (ca != (String*)0 && !castLeftOnly) { s.append(ca); s.appendCString("("); s.append(b); s.appendCString(")"); }
        else s.append(b);
        s.appendCString(")");
        return s;
        }
    final String* mslCompare(IRInsn* ip)
        {
        IROperand* o0 = (IROperand*)ip.ops().get((u32)0);
        IROperand* o1 = (IROperand*)ip.ops().get((u32)1);
        String* t = self.mslTypeOf(o0) != (String*)0 ? self.mslTypeOf(o0) : self.mslTypeOf(o1);
        if (t == (String*)0) return (String*)0;
        i32 bk = parBoolImmCmp(ip, t);
        if (bk >= (i32)0) return String.withCString(bk != (i32)0 ? "true" : "false");
        String* a = mslExpr(o0, t);
        String* b = mslExpr(o1, t);
        if (a == (String*)0 || b == (String*)0) return (String*)0;
        String* p = ip.pred();
        String* sym = (String*)0;
        String* cast = (String*)0;
        if (ip.isOp(opFCmp))
            {
            if (p.equals(String.withCString("OEQ"))) sym = String.withCString(" == ");
            else if (p.equals(String.withCString("ONE"))) sym = String.withCString(" != ");
            else if (p.equals(String.withCString("OLT"))) sym = String.withCString(" < ");
            else if (p.equals(String.withCString("OGT"))) sym = String.withCString(" > ");
            else if (p.equals(String.withCString("OLE"))) sym = String.withCString(" <= ");
            else if (p.equals(String.withCString("OGE"))) sym = String.withCString(" >= ");
            }
        else
            {
            if (p.equals(String.withCString("EQ"))) sym = String.withCString(" == ");
            else if (p.equals(String.withCString("NE"))) sym = String.withCString(" != ");
            else if (p.equals(String.withCString("SLT"))) { sym = String.withCString(" < "); cast = mslSigned(t); }
            else if (p.equals(String.withCString("SGT"))) { sym = String.withCString(" > "); cast = mslSigned(t); }
            else if (p.equals(String.withCString("SLE"))) { sym = String.withCString(" <= "); cast = mslSigned(t); }
            else if (p.equals(String.withCString("SGE"))) { sym = String.withCString(" >= "); cast = mslSigned(t); }
            else if (p.equals(String.withCString("ULT"))) { sym = String.withCString(" < "); cast = mslUnsigned(t); }
            else if (p.equals(String.withCString("UGT"))) { sym = String.withCString(" > "); cast = mslUnsigned(t); }
            else if (p.equals(String.withCString("ULE"))) { sym = String.withCString(" <= "); cast = mslUnsigned(t); }
            else if (p.equals(String.withCString("UGE"))) { sym = String.withCString(" >= "); cast = mslUnsigned(t); }
            }
        if (sym == (String*)0) return (String*)0;
        if (ip.isOp(opFCmp) && _mSubn && IRType.is(t, tyF32))
            {
            // > and >= are < and <= the other way round. As the reference.
            bool swap = p.equals(String.withCString("OGT")) || p.equals(String.withCString("OGE"));
            string sr = p.equals(String.withCString("OEQ")) ? "xcFeqRn" : p.equals(String.withCString("ONE")) ? "xcFneRn"
                     : p.equals(String.withCString("OLT")) || p.equals(String.withCString("OGT")) ? "xcFltRn" : "xcFleRn";
            String* fn = mslSoftFloat(sr);
            if (fn == (String*)0) return (String*)0;
            String* e = String.withString(fn); e.appendCString("("); e.append(swap ? b : a); e.appendCString(", "); e.append(swap ? a : b); e.appendCString(")");
            return e;
            }
        String* s = String.withCString("(");
        if (cast != (String*)0 && !IRType.is(t, tyBool))
            {
            s.append(cast); s.appendCString("("); s.append(a); s.appendCString(")"); s.append(sym);
            s.append(cast); s.appendCString("("); s.append(b); s.appendCString(")");
            }
        else
            { s.append(a); s.append(sym); s.append(b); }
        s.appendCString(")");
        return s;
        }
    // The maths intrinsics, by the callee's name, as precise Metal functions (§7).
    final String* mslIntrinsic(String* callee)
        {
        if (!self.parIsMathCallee(callee)) return (String*)0;
        String* m = callee;
        if (m.hasPrefix(String.withCString("Math$"))) m = m.substringBytes((u32)5, m.byteLength() - (u32)5);
        String* cut = String.withCString("");
        for (u32 i = (u32)0; i < m.byteLength(); i = i + (u32)1)
            {
            if (m.byteAt(i) == (u8)'_' && i + (u32)1 < m.byteLength() && m.byteAt(i + (u32)1) == (u8)'_') break;
            cut.appendByte(m.byteAt(i));
            }
        m = cut;
        if (m.hasPrefix(String.withCString("_xm_"))) m = m.substringBytes((u32)4, m.byteLength() - (u32)4);
        if (m.hasSuffix(String.withCString("f")) && m.byteLength() > (u32)3) m = m.substringBytes((u32)0, m.byteLength() - (u32)1);
        if (m.equals(String.withCString("sqrt"))) return String.withCString("precise::sqrt");
        if (m.equals(String.withCString("sin"))) return String.withCString("precise::sin");
        if (m.equals(String.withCString("cos"))) return String.withCString("precise::cos");
        if (m.equals(String.withCString("exp"))) return String.withCString("precise::exp");
        if (m.equals(String.withCString("ln")) || m.equals(String.withCString("log"))) return String.withCString("precise::log");
        if (m.equals(String.withCString("pow"))) return String.withCString("precise::pow");
        if (m.equals(String.withCString("floor"))) return String.withCString("floor");
        if (m.equals(String.withCString("fma"))) return String.withCString("fma");
        if (m.equals(String.withCString("abs")) || m.equals(String.withCString("fabs"))) return String.withCString("abs");
        if (m.equals(String.withCString("min"))) return String.withCString("min");
        if (m.equals(String.withCString("max"))) return String.withCString("max");
        return (String*)0;
        }
    // An array reduction's array fits the kernel's threadgroup copy: at most
    // 16 KB of 32-bit elements (the `<op>:<elements>` word), half of what a
    // Metal threadgroup has on Apple silicon. As the reference.
    final bool mslArrTg(i64 k)
        {
        String* w = (String*)_mArrRed.get((Hashable*)String.withI64(k));
        return w != (String*)0 && self.mslArrElems(w) * (i64)4 <= (i64)16384;
        }
    // The atomic that folds x into an element for an operator.
    final String* mslArrFn(u8 c)
        {
        if (c == (u8)'+') return String.withCString("atomic_fetch_add_explicit(");
        if (c == (u8)'|') return String.withCString("atomic_fetch_or_explicit(");
        if (c == (u8)'&') return String.withCString("atomic_fetch_and_explicit(");
        return String.withCString("atomic_fetch_xor_explicit(");
        }
    // The atomic that folds a value into an element, by the reduction's
    // word: + | & ^, min or max (#143).
    final String* mslArrFnW(String* w)
        {
        if (w.byteLength() > (u32)2 && w.byteAt((u32)0) == (u8)'m')
            return String.withCString(w.byteAt((u32)1) == (u8)'i' ? "atomic_fetch_min_explicit(" : "atomic_fetch_max_explicit(");
        return mslArrFn(w.byteAt((u32)0));
        }
    // Whether field k's array reduction compares its elements as signed: a
    // min or max over i32 (#143); its atomics are then atomic_int.
    final bool mslArrSigned(i64 k)
        {
        return self.mslArrIsMinMax(k) && IRType.is(self.mslPointee(_mObj.typeAt((u32)k)), tyI32);
        }
    // The identity an array reduction's threadgroup copy starts from.
    final String* mslArrIdentity(i64 k)
        {
        String* w = (String*)_mArrRed.get((Hashable*)String.withI64(k));
        bool sgn = mslArrSigned(k);
        if (w.byteLength() > (u32)2 && w.byteAt((u32)0) == (u8)'m')
            {
            if (w.byteAt((u32)1) == (u8)'i')
                return String.withCString(sgn ? "2147483647" : "0xffffffffu");
            return String.withCString(sgn ? "(-2147483647 - 1)" : "0u");
            }
        return String.withCString(w.byteAt((u32)0) == (u8)'&' ? "0xffffffffu" : "0u");
        }
    // An update a[k] = a[k] op x (mslArrMatch has just matched it), or a min
    // or max's store (mslArrMinMaxStore): one atomic on the threadgroup's
    // copy of the array, or on the array itself.
    final String* mslArrStore(IRInsn* st)
        {
        String* w = (String*)_mArrRed.get((Hashable*)String.withI64(_mArrK));
        IROperand* a = (IROperand*)st.ops().get((u32)0);
        String* x = mslExpr(_mArrX, self.mslPointee(mslTypeOf(a)));
        if (x == (String*)0) return (String*)0;
        bool sgn = mslArrSigned(_mArrK);
        String* s = mslArrFnW(w);
        if (mslArrTg(_mArrK))
            {
            IRInsn* ea = self.mslDefOf(a);
            String* idx = mslExpr((IROperand*)ea.ops().get((u32)1), (String*)0);
            if (idx == (String*)0) return (String*)0;
            s.appendCString("&ta_"); s.append(String.withI64(_mArrK)); s.appendCString("["); s.append(idx); s.appendCString("]");
            }
        else
            {
            s.appendCString(sgn ? "(device atomic_int*)" : "(device atomic_uint*)"); s.append(self.mslName(a.val()));
            }
        s.appendCString(sgn ? ", int(" : ", uint("); s.append(x); s.appendCString("), memory_order_relaxed);");
        return s;
        }
    final String* mslAssign(IRValue* r, String* e)
        {
        if (e == (String*)0) return (String*)0;
        String* s = self.mslName(r); s.appendCString(" = "); s.append(e); s.appendCString(";"); return s;
        }
    // Whether t is F32 or a vector of F32 lanes. As the reference.
    static bool mslIsF32(String* t)
        {
        return t != (String*)0 && (IRType.is(t, tyF32) || (IRType.isVec(t) && t.hasPrefix(String.withCString("Vec(F32"))));
        }
    // Whether the instruction computes on F32 values in a way an Apple GPU
    // flushes below the normal range (#2118 part 4). As the reference.
    final bool mslFlushes(IRInsn* ip)
        {
        u16 oc = ip.opc();
        if (!(oc == opFAdd || oc == opFSub || oc == opFMul || oc == opFDiv || oc == opFNeg || oc == opFCmp || oc == opFSqrt
              || oc == opCall || oc == opVAdd || oc == opVSub || oc == opVMul || oc == opVDiv || oc == opVFCmp || oc == opVSqrt
              || oc == opVReduceAdd || oc == opVMax || oc == opVMin || oc == opVReduceMax || oc == opVReduceMin))
            return false;
        if (ip.res() != (IRValue*)0 && Lower.mslIsF32(ip.res().ty()))
            return true;
        for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)ip.ops().get(k);
            if ((o.kind() == (u8)OPK_USE || o.kind() == (u8)OPK_IMMF) && Lower.mslIsF32(self.mslTypeOf(o)))
                return true;
            }
        return false;
        }
    final String* mslStatement(IRInsn* ip)
        {
        u16 oc = ip.opc();
        IRValue* r = ip.res();
        String* rt = r != (IRValue*)0 ? r.ty() : (String*)0;
        IROperand* o0 = ip.ops().count() > (u32)0 ? (IROperand*)ip.ops().get((u32)0) : (IROperand*)0;
        // An Apple GPU flushes float subnormals to zero even in the safe maths
        // mode: an accuracy block computing in float stays on the CPU (#2118
        // part 4). As the reference.
        if (!_mFast && !_mHelper && !_mSubn && self.mslFlushes(ip))
            {
            self.parBecause(String.withCString("it computes in float, and an Apple GPU flushes float values below the normal range to zero, and the block's goal is accuracy"));
            return (String*)0;
            }
        // An array reduction's update (mslArrCheck): its load and operation
        // print as nothing, its store as one atomic.
        if (!_mHelper && _mArrSkip != (Map*)0)
            {
            if (r != (IRValue*)0 && _mArrSkip.get((Hashable*)self.mslKey(r)) != (Object*)0)
                return String.withCString("");
            if (oc == opStore && (self.mslArrMatch(ip) || self.mslArrMinMaxStore(ip)))
                return mslArrStore(ip);
            }
        if (oc == opConst)
            return mslAssign(r, mslExpr(o0, rt));
        if (oc == opAdd || oc == opSub || oc == opMul || oc == opUDiv || oc == opSDiv || oc == opURem || oc == opSRem || oc == opAnd || oc == opOr || oc == opXor || oc == opShl || oc == opLShr || oc == opAShr || oc == opFAdd || oc == opFSub || oc == opFMul || oc == opFDiv)
            return mslAssign(r, mslBinary(ip));
        if (oc == opNot)
            {
            String* a = mslExpr(o0, rt);
            if (a == (String*)0) return (String*)0;
            if (IRType.is(rt, tyBool)) return mslAssign(r, mslCat3(String.withCString(""), "!", a));
            String* e = String.withString(self.mslScalar(rt)); e.appendCString("(~"); e.append(a); e.appendCString(")");
            return mslAssign(r, e);
            }
        if (oc == opNeg || oc == opFNeg)
            {
            String* a = mslExpr(o0, rt);
            if (a == (String*)0) return (String*)0;
            String* e = String.withString(self.mslScalar(rt)); e.appendCString("(-");
            if (mslSignedInt(rt)) { e.append(mslUnsigned(rt)); e.appendCString("("); e.append(a); e.appendCString(")"); }
            else e.append(a);
            e.appendCString(")");
            return mslAssign(r, e);
            }
        if (oc == opFSqrt)
            {
            String* a = mslExpr(o0, rt);
            if (a == (String*)0) return (String*)0;
            if (_mSubn && IRType.is(rt, tyF32))
                {
                String* fn = mslSoftFloat("xcFsqrtRn");
                if (fn == (String*)0) return (String*)0;
                String* q = String.withString(fn); q.appendCString("("); q.append(a); q.appendCString(")");
                return mslAssign(r, q);
                }
            String* e = String.withCString(_mFast ? "fast::sqrt(" : "precise::sqrt("); e.append(a); e.appendCString(")");
            return mslAssign(r, e);
            }
        if (oc == opICmp || oc == opFCmp)
            return mslAssign(r, mslCompare(ip));
        if (oc == opZExt || oc == opSExt || oc == opTrunc || oc == opSIToFp || oc == opUIToFp || oc == opFpToSI || oc == opFpToUI || oc == opCopy)
            {
            String* st = self.mslTypeOf(o0) != (String*)0 ? self.mslTypeOf(o0) : rt;
            String* a = mslExpr(o0, st);
            if (a == (String*)0 || self.mslScalar(rt) == (String*)0) return (String*)0;
            // Widen through the source's own signedness, as the CPU does.
            if (oc == opZExt) { String* w = String.withString(mslUnsigned(st)); w.appendCString("("); w.append(a); w.appendCString(")"); a = w; }
            else if (oc == opSExt) { String* w = String.withString(mslSigned(st)); w.appendCString("("); w.append(a); w.appendCString(")"); a = w; }
            // A conversion float-range proved in range (`unchecked`) is the
            // plain cast, as on the CPU. As the reference.
            if ((oc == opFpToSI || oc == opFpToUI) && IRType.is(st, tyF32) && !(ip.pred() != (String*)0 && ip.pred().equals(String.withCString("unchecked"))))
                return mslAssign(r, mslFpToInt(rt, a, oc == opFpToSI));
            String* e = String.withString(self.mslScalar(rt)); e.appendCString("("); e.append(a); e.appendCString(")");
            return mslAssign(r, e);
            }
        if (oc == opSelect)
            {
            String* c = mslExpr(o0, (String*)0);
            String* a = mslExpr((IROperand*)ip.ops().get((u32)1), rt);
            String* b = mslExpr((IROperand*)ip.ops().get((u32)2), rt);
            if (c == (String*)0 || a == (String*)0 || b == (String*)0) return (String*)0;
            String* e = String.withString(c); e.appendCString(" ? "); e.append(a); e.appendCString(" : "); e.append(b);
            return mslAssign(r, e);
            }
        if (oc == opFieldAddr)
            {
            i64 k = self.mslSelfField(ip);
            // The slot of a captured array: only ever loaded, and that load is
            // the buffer itself, so the slot's address needs no code.
            if (k >= (i64)0 && self.mslIsPtr(_mObj.typeAt((u32)k)))
                return String.withCString("");
            String* sp = (String*)_mSpace.get((Hashable*)self.mslKey(r));
            String* pt = mslPtrType(rt, sp);
            if (pt == (String*)0) return (String*)0;
            if (k >= (i64)0)
                {
                String* e = String.withCString("("); e.append(pt); e.appendCString(")(st + "); e.append(String.withU32(_mObj.offsetAt((u32)k))); e.appendCString(")");
                return mslAssign(r, e);
                }
            // A field of a struct element in a buffer: by its byte offset.
            IRLayout* l = self.mslLayoutOf(mslPointee(self.mslTypeOf(o0)));
            IROperand* fo = (IROperand*)ip.ops().get((u32)1);
            if (l == (IRLayout*)0 || fo.kind() != (u8)OPK_IMMI || fo.imm() < (i64)0 || fo.imm() >= (i64)l.fieldCount()) return (String*)0;
            String* e = String.withCString("("); e.append(pt); e.appendCString(")((");
            e.append(mslSpaceName(sp));
            e.appendCString(" uchar*)"); e.append(self.mslName(o0.val())); e.appendCString(" + "); e.append(String.withU32(l.offsetAt((u32)fo.imm()))); e.appendCString(")");
            return mslAssign(r, e);
            }
        if (oc == opElementAddr)
            {
            String* idx = mslExpr((IROperand*)ip.ops().get((u32)1), (String*)0);
            if (idx == (String*)0) return (String*)0;
            return mslAssign(r, mslCat3(mslName(o0.val()), " + ", idx));
            }
        if (oc == opBitcast)
            {
            String* pt = self.mslIsPtr(rt) ? mslPtrType(rt, (String*)_mSpace.get((Hashable*)self.mslKey(r))) : self.mslScalar(rt);
            if (pt == (String*)0) return (String*)0;
            // A pointer cast to another element type: Metal refuses as_type
            // of a pointer, and a pointer converted to a wider or narrower
            // element reaches elements the block's footprint does not name,
            // so the block keeps the CPU, as on Vulkan and WebGPU. As the
            // reference.
            if (self.mslIsPtr(rt)) return (String*)0;
            // MSL's as_type refuses bool on either side ("as_type cast from
            // 'bool' to 'char' is not allowed"); a bool and a byte are the same
            // value, so it converts. As the reference.
            String* st = (o0.kind() == (u8)OPK_USE && o0.val() != (IRValue*)0) ? o0.val().ty() : o0.ty();
            if (IRType.is(rt, tyBool) || (st != (String*)0 && IRType.is(st, tyBool)))
                {
                String* c = String.withString(pt); c.appendCString("("); c.append(mslExpr(o0, (String*)0)); c.appendCString(")");
                return mslAssign(r, c);
                }
            String* e = String.withCString("as_type<"); e.append(pt); e.appendCString(">("); e.append(mslExpr(o0, (String*)0)); e.appendCString(")");
            return mslAssign(r, e);
            }
        if (oc == opLoad)
            {
            String* buf = (String*)_mBufOf.get((Hashable*)self.mslKey(r));
            if (buf != (String*)0) return mslAssign(r, mslCat3(String.withCString("buf_"), "", buf));
            String* arr = !_mHelper && _mArrOf != (Map*)0 ? (String*)_mArrOf.get((Hashable*)self.mslKey(r)) : (String*)0;
            if (arr != (String*)0) return mslAssign(r, mslCat3(String.withCString("arr_"), "", arr));
            if (mslScalar(rt) == (String*)0) return (String*)0;
            if (parSinitFlag(o0)) return mslAssign(r, mslCat3(mslScalar(rt), "", String.withCString("(2)")));
            return mslAssign(r, mslCat3(String.withCString("*"), "", self.mslName(o0.val())));
            }
        if (oc == opStore)
            {
            if (o0.kind() != (u8)OPK_USE) return (String*)0;
            String* v = mslExpr((IROperand*)ip.ops().get((u32)1), self.mslPointee(mslTypeOf(o0)));
            if (v == (String*)0) return (String*)0;
            String* s = String.withCString("*"); s.append(self.mslName(o0.val())); s.appendCString(" = "); s.append(v); s.appendCString(";");
            return s;
            }
        if (oc == opCall)
            {
            String* callee = o0.name();
            // The static-init machinery: the host has run it.
            if (callee.equals(String.withCString("_xtc_sinit_run")) || callee.hasSuffix(String.withCString("$init")))
                return String.withCString("");
            // An integer divide by zero: the thread's first lowers its site's
            // flag word to the thread's first item (its low 32 bits: a run
            // split over dispatches restarts the thread index, not the item);
            // the host names the site whose word holds the lowest, the first
            // a serial run meets (#1926).
            if (callee.equals(String.withCString("_xt_div_zero")) && _mUsesDz && !_mHelper)
                {
                i64 k = self.mslDzIndex(ip);
                if (k < (i64)0) return (String*)0;
                return String.withFormat("if (!dzhit) { dzhit = true; atomic_fetch_min_explicit((device atomic_uint*)xflag + %lld, uint(lo), memory_order_relaxed); }", k);
                }
            // A float's bits and back (FloatPack.xc, ParSoftFloat.xc): Metal's
            // bit cast. As the reference.
            bool toBits = callee.equals(String.withCString("_xt_fpk_bits")) || callee.equals(String.withCString("xcF32Bits"));
            if ((toBits || callee.equals(String.withCString("_xt_fpk_float")) || callee.equals(String.withCString("xcF32FromBits")))
                && ip.ops().count() >= (u32)2)
                {
                IROperand* bo = (IROperand*)ip.ops().get((u32)1);
                String* bt = self.mslTypeOf(bo);
                String* be = mslExpr(bo, bt != (String*)0 ? bt : rt);
                if (be == (String*)0) return (String*)0;
                String* e = String.withCString(toBits ? "as_type<uint>(" : "as_type<float>(");
                e.append(be); e.appendCString(")");
                return mslAssign(r, e);
                }
            // f16 to and from float in Metal's own half (the reference explains).
            bool unpack16 = callee.equals(String.withCString("_xt_fpk_unpack"));
            if ((unpack16 || callee.equals(String.withCString("_xt_fpk_pack_f32"))) && ip.ops().count() >= (u32)4
                && mslPackConst((IROperand*)ip.ops().get((u32)2)) == (i64)5 && mslPackConst((IROperand*)ip.ops().get((u32)3)) == (i64)10)
                {
                IROperand* ho = (IROperand*)ip.ops().get((u32)1);
                String* ht = self.mslTypeOf(ho);
                String* he = mslExpr(ho, ht != (String*)0 ? ht : rt);
                if (he == (String*)0) return (String*)0;
                string hc = he.cString();
                if (unpack16)
                    return mslAssign(r, String.withFormat("(ushort(%s) & 0x7FFFu) > 0x7C00u ? as_type<float>(((uint(ushort(%s)) & 0x8000u) << 16) | 0x7F800000u | ((uint(ushort(%s)) & 0x3FFu) << 13)) : float(as_type<half>(ushort(%s)))",
                                                          hc, hc, hc, hc));
                return mslAssign(r, String.withFormat("(as_type<uint>(%s) & 0x7FFFFFFFu) > 0x7F800000u ? ushort(((as_type<uint>(%s) >> 16) & 0x8000u) | 0x7E00u | ((as_type<uint>(%s) >> 13) & 0x3FFu)) : as_type<ushort>(half(%s))",
                                                      hc, hc, hc, hc));
                }
            // Under :goal(accuracy) an accuracy block's exp, ln, pow and tanh
            // are the deterministic routines (#2107).
            if (!_mFast)
                {
                String* det = self.parDetMathName(callee, rt);
                // pow(float, i16): the routine takes a float, and Metal
                // converts the short argument as the wrapper does (#2107).
                if (det == (String*)0 && IRType.is(rt, tyF32) && callee.equals(String.withCString("Math$pow__f_i16")))
                    det = String.withCString("xcFdetPow");
                if (det != (String*)0) callee = det;
                }
            String* fn = mslIntrinsic(callee);
            // The speed goal: Metal's fast versions, in place of the precise ones.
            if (_mFast && fn != (String*)0 && fn.hasPrefix(String.withCString("precise::")))
                fn = self.ptxCat("fast::", fn.substringFromByte((u32)9));
            bool isVoid = rt == (String*)0 || IRType.is(rt, tyMem);
            if (fn == (String*)0)
                {
                // A function of the program: printed once, before the kernel.
                fn = mslHelperNamed(callee);
                if (fn == (String*)0) return (String*)0;
                }
            else if (isVoid)
                return (String*)0;
            String* e = String.withString(fn); e.appendCString("(");
            bool first = true;
            for (u32 k = (u32)1; k < ip.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)ip.ops().get(k);
                String* ot = self.mslTypeOf(o);
                if (ot != (String*)0 && IRType.is(ot, tyMem)) continue;
                String* a = mslExpr(o, ot != (String*)0 ? ot : rt);
                if (a == (String*)0) return (String*)0;
                if (!first) e.appendCString(", ");
                e.append(a);
                first = false;
                }
            e.appendCString(")");
            if (isVoid) { e.appendCString(";"); return e; }
            return mslAssign(r, e);
            }
        if (oc == opAddrOf)
            {
            if (_mSinit.get((Hashable*)self.mslKey(r)) != (Object*)0) return String.withCString("");
            if (_mDz.get((Hashable*)self.mslKey(r)) != (Object*)0) return String.withCString("");
            String* lk = (String*)_mLocalOf.get((Hashable*)self.mslKey(r));
            if (lk != (String*)0)
                return mslAssign(r, mslCat3(String.withCString("loc_"), "", lk));
            String* tn = (String*)_mTableOf.get((Hashable*)self.mslKey(r));
            if (tn != (String*)0)
                {
                u32 ti = (u32)0;
                for (u32 q = (u32)0; q < _mTables.count(); q = q + (u32)1)
                    if (((String*)_mTables.get(q)).equals(tn)) ti = q;
                return mslAssign(r, mslCat3(String.withCString("tbl_"), "", String.withU32(ti)));
                }
            String* g = (String*)_mGlobalOf.get((Hashable*)self.mslKey(r));
            if (g == (String*)0) return (String*)0;
            u32 gi = (u32)0;
            for (u32 q = (u32)0; q < _mGlobals.count(); q = q + (u32)1)
                if (((String*)_mGlobals.get(q)).equals(g)) gi = q;
            return mslAssign(r, mslCat3(String.withCString("glob_"), "", String.withU32(gi)));
            }
        if (oc == opDbgValue)
            return String.withCString("");
        return (String*)0;
        }
    // The declarations and the dispatch-loop body of f (a kernel or a
    // helper): true when every instruction printed.
    final bool mslBody(IRFunc* f, String* decls, String* body)
        {
        u32 ord = (u32)0;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            _mBlk.set((Hashable*)bb.name(), (Object*)String.withU32(b));
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.phis().get(i);
                if (ip.res() != (IRValue*)0 && !IRType.is(ip.res().ty(), tyMem))
                    { _mOrd.set((Hashable*)self.mslKey(ip.res()), (Object*)String.withU32(ord)); ord = ord + (u32)1; }
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0 && !IRType.is(ip.res().ty(), tyMem))
                    { _mOrd.set((Hashable*)self.mslKey(ip.res()), (Object*)String.withU32(ord)); ord = ord + (u32)1; }
                }
            }
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ph = (IRInsn*)bb.phis().get(i);
                if (ph.res() == (IRValue*)0 || IRType.is(ph.res().ty(), tyMem)) continue;
                // A phi of pointers takes its incomings' space.
                if (mslIsPtr(ph.res().ty()))
                    for (u32 k = (u32)1; k < ph.ops().count(); k = k + (u32)2)
                        {
                        String* sp = self.mslSpaceOfOp((IROperand*)ph.ops().get(k));
                        if (sp != (String*)0) _mSpace.set((Hashable*)self.mslKey(ph.res()), (Object*)sp);
                        }
                decls.append(mslDecl(ph.res()));
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0 && !IRType.is(ip.res().ty(), tyMem))
                    decls.append(mslDecl(ip.res()));
                }
            }
        // The work item's own arrays, in the order first met.
        for (u32 q = (u32)0; q < _mLocalDecls.count(); q = q + (u32)1)
            decls.append((String*)_mLocalDecls.get(q));
        if (_mFailed) return false;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            body.appendCString("        case "); body.append(String.withU32(b)); body.appendCString(": {\n");
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                String* st = mslStatement((IRInsn*)bb.insns().get(i));
                if (st == (String*)0) { self.parBecause(parWhyFor((IRInsn*)bb.insns().get(i), false)); return false; }
                if (st.byteLength() > (u32)0) { body.appendCString("            "); body.append(st); body.appendCString("\n"); }
                }
            IRInsn* t = bb.term();
            if (t == (IRInsn*)0) return false;
            if (t.isOp(opBranch))
                body.append(mslEdge(bb, ((IROperand*)t.ops().get((u32)0)).blk(), "            "));
            else if (t.isOp(opCondBranch))
                {
                String* c = mslExpr((IROperand*)t.ops().get((u32)0), (String*)0);
                if (c == (String*)0) return false;
                body.appendCString("            if ("); body.append(c); body.appendCString(") {\n");
                body.append(mslEdge(bb, ((IROperand*)t.ops().get((u32)1)).blk(), "                "));
                body.appendCString("            }\n");
                body.append(mslEdge(bb, ((IROperand*)t.ops().get((u32)2)).blk(), "            "));
                }
            else if (t.isOp(opReturn))
                {
                // A helper returns its value; the kernel just stops.
                IROperand* rv = t.ops().count() > (u32)0 ? (IROperand*)t.ops().get((u32)0) : (IROperand*)0;
                String* rvt = rv != (IROperand*)0 ? self.mslTypeOf(rv) : (String*)0;
                if (_mHelper && rvt != (String*)0 && !IRType.is(rvt, tyMem))
                    {
                    String* e = mslExpr(rv, rvt);
                    if (e == (String*)0) return false;
                    body.appendCString("            return "); body.append(e); body.appendCString(";\n");
                    }
                else if (_mHelper)
                    body.appendCString("            return;\n");
                else
                    body.appendCString("            pc = 0xffffffffu; continue;\n");
                }
            // After a divide by zero has raised the flag: this work item stops,
            // as at its end, so the barriers and the reduction still run.
            else if (t.isOp(opUnreachable) && _mUsesDz && !_mHelper)
                body.appendCString("            pc = 0xffffffffu; continue;\n");
            else
                return false;
            body.appendCString("        }\n");
            }
        return !_mFailed;
        }

    // A helper the kernel calls: `static <ret> <name>(<params>)`, its body the
    // same dispatch loop. Scalars only, in and out.
    final String* mslHelper(IRFunc* g, String* name)
        {
        // The caller's state, back afterwards.
        Map* sDef = _mDef; Map* sSpace = _mSpace; Map* sBufOf = _mBufOf; Map* sOrd = _mOrd;
        Map* sBlk = _mBlk; Map* sBufs = _mBufs; Map* sReds = _mReds; IRLayout* sObj = _mObj;
        bool sFailed = _mFailed; bool sHelper = _mHelper; Map* sParams = _mParams; Map* sSinit = _mSinit; Map* sDz = _mDz; Array* sDzSites = _mDzSites; Map* sDzIdx = _mDzIdx; bool sUsesDz = _mUsesDz; String* sDzFile = _mDzFile; String* sWhy = _mWhy;
        Map* sLocalOf = _mLocalOf; Map* sLocalIndex = _mLocalIndex; Array* sLocalDecls = _mLocalDecls; Array* sLocalBytes = _mLocalBytes; Array* sLocalElem = _mLocalElem;
        Map* sTableOf = _mTableOf;
        Array* sSucc = _sSucc; Array* sRpo = _sRpo; Array* sFwd = _sFwd; Map* sLoop = _sLoop; Map* sExit = _sExit;
        Array* sIpdom = _sIpdom; IRFunc* sFn = _sFn;
        String* out = mslHelperText(g, name);
        _mHelperWhy = _mWhy;
        _mDef = sDef; _mSpace = sSpace; _mBufOf = sBufOf; _mOrd = sOrd;
        _mBlk = sBlk; _mBufs = sBufs; _mReds = sReds; _mObj = sObj;
        _mFailed = sFailed; _mHelper = sHelper; _mParams = sParams; _mSinit = sSinit; _mDz = sDz; _mDzSites = sDzSites; _mDzIdx = sDzIdx; _mUsesDz = sUsesDz; _mDzFile = sDzFile; _mWhy = sWhy;
        _mLocalOf = sLocalOf; _mLocalIndex = sLocalIndex; _mLocalDecls = sLocalDecls; _mLocalBytes = sLocalBytes; _mLocalElem = sLocalElem;
        _mTableOf = sTableOf;
        _sSucc = sSucc; _sRpo = sRpo; _sFwd = sFwd; _sLoop = sLoop; _sExit = sExit; _sIpdom = sIpdom; _sFn = sFn;
        return out;
        }
    final String* mslHelperText(IRFunc* g, String* name)
        {
        _mDef = new Map(); _mSpace = new Map(); _mBufOf = new Map(); _mOrd = new Map();
        _mBlk = new Map(); _mBufs = new Map(); _mReds = new Map(); _mFailed = false; _mSinit = new Map(); _mDz = new Map(); _mDzSites = new Array(); _mDzIdx = new Map(); _mUsesDz = false; _mDzFile = (String*)0; _mWhy = (String*)0; _mLocalOf = new Map(); _mLocalIndex = new Map(); _mLocalDecls = new Array(); _mLocalBytes = new Array(); _mLocalElem = new Array();
        _mHelper = true;
        _mParams = new Map();
        if (!self.mslAnalyse(g)) return (String*)0;
        String* params = String.withCString("");
        for (u32 k = (u32)0; k + (u32)1 < g.params().count(); k = k + (u32)1)
            {
            IRValue* pv = (IRValue*)g.params().get(k);
            String* t = self.mslScalar(pv.ty());
            if (t == (String*)0) return (String*)0;
            _mParams.set((Hashable*)self.mslKey(pv), (Object*)String.withU32(k));
            if (k > (u32)0) params.appendCString(", ");
            params.append(t); params.appendCString(" p"); params.append(String.withU32(k));
            }
        String* rt = g.ret();
        String* ret = (rt == (String*)0 || IRType.is(rt, tyVoid) || IRType.is(rt, tyMem))
                          ? String.withCString("void") : self.mslScalar(rt);
        if (ret == (String*)0) return (String*)0;
        String* decls = String.withCString("");
        String* body = String.withCString("");
        if (!mslBody(g, decls, body)) return (String*)0;
        String* out = String.withCString("static ");
        out.append(ret); out.appendCString(" "); out.append(name); out.appendCString("("); out.append(params); out.appendCString(")\n{\n");
        out.append(decls);
        String* structured = sStructured(g, "    ");
        if (structured != (String*)0)
            out.append(structured);
        else
            {
            out.appendCString("    uint pc = 0;\n    while (pc != 0xffffffffu) {\n        switch (pc) {\n");
            out.append(body);
            out.appendCString("        default: pc = 0xffffffffu; continue;\n        }\n    }\n");
            }
        if (!ret.equals(String.withCString("void")))
            { out.appendCString("    return "); out.append(ret); out.appendCString("(0);\n"); }
        out.appendCString("}\n");
        return out;
        }
    }
