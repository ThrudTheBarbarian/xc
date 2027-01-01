// LowerParCommon.xc — what the GPU kernel printers share: the Metal plan of a kernel's control flow, its values and types.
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

    class Lower (ParCommon)
    {

    final String* mslScalar(String* t)
        {
        if (t == (String*)0) return (String*)0;
        String* base = (String*)0;
        if (IRType.is(t, tyI8)) base = String.withCString("char");
        else if (IRType.is(t, tyU8)) base = String.withCString("uchar");
        else if (IRType.is(t, tyI16)) base = String.withCString("short");
        else if (IRType.is(t, tyU16)) base = String.withCString("ushort");
        else if (IRType.is(t, tyI32)) base = String.withCString("int");
        else if (IRType.is(t, tyU32)) base = String.withCString("uint");
        else if (IRType.is(t, tyI64)) base = String.withCString("long");
        else if (IRType.is(t, tyU64)) base = String.withCString("ulong");
        else if (IRType.is(t, tyF32)) base = String.withCString("float");
        else if (IRType.is(t, tyBool)) return String.withCString("bool");
        else return (String*)0; // f64 (refused on Metal, §7), aggregates, vectors
        // Inside a vectorised body every value is a lane vector: uint -> uint2.
        if (_mVecW == (u32)2)
            base.appendCString("2");
        return base;
        }
    // An element's size in a GPU buffer, on every GPU lowering (Metal, SPIR-V,
    // WGSL, PTX): its storage with 8-byte pointers, an aggregate's layout size
    // (#436: the three lowerings each had a helper that answered pointers,
    // aggregates and vectors differently).
    final u32 gpuBytes(String* t)
        {
        IRLayout* l = self.mslLayoutOf(t);
        if (l != (IRLayout*)0)
            return l.size();
        return IRType.storageBytes(t, (u32)8);
        }
    final bool mslIsPtr(String* t)
        {
        return IRType.isPtr(t);
        }
    // `Ptr(X, window)` -> X (X may hold its own parentheses).
    final String* mslPointee(String* t)
        {
        if (!mslIsPtr(t)) return (String*)0;
        u32 depth = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1)
            {
            u8 c = t.byteAt(i);
            if (c == (u8)'(') depth = depth + (u32)1;
            else if (c == (u8)')') { if (depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4); depth = depth - (u32)1; }
            else if (c == (u8)',' && depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4);
            }
        return (String*)0;
        }
    // `Agg(n)` -> layout n.
    final IRLayout* mslLayoutOf(String* t)
        {
        if (t == (String*)0 || !IRType.isAgg(t)) return (IRLayout*)0;
        u32 n = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength() && t.byteAt(i) >= (u8)'0' && t.byteAt(i) <= (u8)'9'; i = i + (u32)1)
            n = n * (u32)10 + (u32)(t.byteAt(i) - (u8)'0');
        if (n >= _m.layouts().count()) return (IRLayout*)0;
        return (IRLayout*)_m.layouts().get(n);
        }
    final String* mslKey(IRValue* v) { return String.withU32(v.seq()); }
    final IRInsn* mslDefOf(IROperand* op)
        {
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0) return (IRInsn*)0;
        return (IRInsn*)_mDef.get((Hashable*)mslKey(op.val()));
        }
    final String* mslName(IRValue* v)
        {
        if (_mHelper && _mParams != (Map*)0)
            {
            String* pk = (String*)_mParams.get((Hashable*)mslKey(v));
            if (pk != (String*)0)
                {
                String* ps = String.withCString("p");
                ps.append(pk);
                return ps;
                }
            }
        String* s = String.withCString("v");
        String* o = (String*)_mOrd.get((Hashable*)mslKey(v));
        s.append(o != (String*)0 ? o : String.withCString("0"));
        return s;
        }
    // A comparison of a bool with a constant other than 0 or 1, as a
    // narrowing cast of the bool leaves it (in `(u8)(x != y) < (u8)100` the
    // cast is no instruction): the result, 1 or 0, as the bool is 0 or 1 and
    // never the constant. -1 for any other comparison.
    final i32 parBoolImmCmp(IRInsn* ip, String* t)
        {
        if (t == (String*)0 || !IRType.is(t, tyBool) || !ip.isOp(opICmp)) return (i32)-1;
        IROperand* o0 = (IROperand*)ip.ops().get((u32)0);
        IROperand* o1 = (IROperand*)ip.ops().get((u32)1);
        bool left = o1.kind() == (u8)OPK_IMMI && o1.imm() != (i64)0 && o1.imm() != (i64)1;
        if (!left && !(o0.kind() == (u8)OPK_IMMI && o0.imm() != (i64)0 && o0.imm() != (i64)1)) return (i32)-1;
        i64 k = left ? o1.imm() : o0.imm();
        String* p = ip.pred();
        if (p.equals(String.withCString("EQ"))) return (i32)0;
        if (p.equals(String.withCString("NE"))) return (i32)1;
        bool below = k > (i64)1 || (k < (i64)0 && !p.hasPrefix(String.withCString("S")));
        bool lt = p.hasSuffix(String.withCString("LT")) || p.hasSuffix(String.withCString("LE"));
        return lt == (left == below) ? (i32)1 : (i32)0;
        }
    // The integer type an integer comparison with a bool operand compares in
    // (a narrowing cast of a comparison's result is no instruction, so in
    // `(u8)(x != y) == (u8)z` the kernel compares a bool with a u8): the
    // other operand's type, or u32 for two bools compared by order, or the
    // constant's type for a bool compared by order with 0 or 1. The bool
    // operand then takes its 0 or 1 in that type. Null when no operand is a
    // bool, or for a comparison of bools by equality, which the kernel makes
    // between bools. t0 and t1 are the operands' types, null for a constant.
    final String* parBoolCmpType(IRInsn* ip, String* t0, String* t1)
        {
        if (!ip.isOp(opICmp)) return (String*)0;
        bool b0 = IRType.is(t0, tyBool);
        bool b1 = IRType.is(t1, tyBool);
        if (!b0 && !b1) return (String*)0;
        String* p = ip.pred();
        bool eq = p.equals(String.withCString("EQ")) || p.equals(String.withCString("NE"));
        if (b0 && b1) return eq ? (String*)0 : String.withCString("U32");
        IROperand* other = (IROperand*)ip.ops().get(b0 ? (u32)1 : (u32)0);
        String* ot = b0 ? t1 : t0;
        if (other.kind() == (u8)OPK_USE) return IRType.isInt(ot) ? ot : (String*)0;
        if (eq || other.kind() != (u8)OPK_IMMI) return (String*)0;
        return IRType.isInt(other.ty()) ? other.ty() : String.withCString("U32");
        }
    final String* mslTypeOf(IROperand* op)
        {
        if (op.kind() == (u8)OPK_USE && op.val() != (IRValue*)0) return op.val().ty();
        return (String*)0;
        }
    // `FieldAddr self, #k` -> k, else -1. `self` is the value the body uses
    // without defining it.
    final i64 mslSelfField(IRInsn* d)
        {
        if (_mHelper)
            return (i64)-1;
        if (d == (IRInsn*)0 || !d.isOp(opFieldAddr) || d.ops().count() < 2) return -1;
        IROperand* b = (IROperand*)d.ops().get((u32)0);
        IROperand* k = (IROperand*)d.ops().get((u32)1);
        if (b.kind() != (u8)OPK_USE || b.val() == (IRValue*)0 || _mDef.get((Hashable*)mslKey(b.val())) != (Object*)0 || k.kind() != (u8)OPK_IMMI)
            return (i64)-1;
        return k.imm();
        }
    // A :constant capture field (the placeholder's `c<field>;` words).
    final bool mslIsConst(i64 k)
        {
        return _mConst != (Map*)0 && _mConst.get((Hashable*)String.withI64(k)) != (Object*)0;
        }
    final String* mslSpaceOfOp(IROperand* op)
        {
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0) return (String*)0;
        return (String*)_mSpace.get((Hashable*)mslKey(op.val()));
        }
    // Is r used by nothing but `_xt_div_zero` calls (as their site)? Then it
    // is a divide-by-zero site and the kernel raises its flag word instead.
    final bool mslDzSiteOnly(IRFunc* f, IRValue* r)
        {
        String* key = mslKey(r);
        bool any = false;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            u32 n = bb.insns().count();
            for (u32 i = (u32)0; i <= n; i = i + (u32)1)
                {
                IRInsn* ip = i < n ? (IRInsn*)bb.insns().get(i) : bb.term();
                if (ip == (IRInsn*)0)
                    continue;
                bool uses = false;
                for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && mslKey(o.val()).equals(key))
                        uses = true;
                    }
                if (!uses)
                    continue;
                if (!mslIsDzCall(ip))
                    return false;
                any = true;
                }
            }
        return any;
        }

    // A site's flag value: (line << 12) | column, the column capped at 4095,
    // which the host turns back into `file:line:col` with the file the header
    // names (`dz=<file>`). The first site's file is the block's.
    final String* mslDzCode(Array* b)
        {
        u32 n = b.count();
        if (n > (u32)0 && ((Number*)b.get(n - (u32)1)).asU32() == (u32)0)
            n = n - (u32)1;
        u32 c2 = n;
        while (c2 > (u32)0 && ((Number*)b.get(c2 - (u32)1)).asU32() != (u32)':')
            c2 = c2 - (u32)1;
        u32 c1 = c2 > (u32)0 ? c2 - (u32)1 : (u32)0;
        while (c1 > (u32)0 && ((Number*)b.get(c1 - (u32)1)).asU32() != (u32)':')
            c1 = c1 - (u32)1;
        u32 line = (u32)0;
        for (u32 i = c1; i + (u32)1 < c2; i = i + (u32)1)
            line = line * (u32)10 + (((Number*)b.get(i)).asU32() - (u32)'0');
        u32 col = (u32)0;
        for (u32 i = c2; i < n; i = i + (u32)1)
            col = col * (u32)10 + (((Number*)b.get(i)).asU32() - (u32)'0');
        if (col > (u32)4095)
            col = (u32)4095;
        if (_mDzFile == (String*)0 && c1 > (u32)0)
            {
            String* f = String.withCString("");
            for (u32 i = (u32)0; i + (u32)1 < c1; i = i + (u32)1)
                f.appendByte((u8)((Number*)b.get(i)).asU32());
            _mDzFile = f;
            }
        return String.withU32((line << (u32)12) | col);
        }

    // A site's code (mslDzCode's decimal) as the number the binary printers
    // store.
    // The header's ` dzc=<c0>.<c1>…`: each site's (line << 12) | column, in
    // site order, so the host names the site whose flag word holds the lowest
    // thread (#1926). Written after ` dz=<file>`.
    final String* mslDzList(void)
        {
        String* out = String.withCString(" dzc=");
        for (u32 k = (u32)0; k < _mDzSites.count(); k = k + (u32)1)
            {
            if (k > (u32)0)
                out.appendByte((u8)'.');
            out.append((String*)_mDzSites.get(k));
            }
        return out;
        }

    // A divide-by-zero call's site: its k (its flag word), or -1 (#1926).
    final i64 mslDzIndex(IRInsn* ip)
        {
        if (ip.ops().count() <= (u32)1 || ((IROperand*)ip.ops().get((u32)1)).kind() != (u8)OPK_USE)
            return (i64)-1;
        Number* k = (Number*)_mDzIdx.get((Hashable*)mslKey(((IROperand*)ip.ops().get((u32)1)).val()));
        return k == (Number*)0 ? (i64)-1 : (i64)k.asU32();
        }

    final u32 mslDzNum(String* code)
        {
        u32 v = (u32)0;
        for (u32 i = (u32)0; i < code.byteLength(); i = i + (u32)1)
            v = v * (u32)10 + ((u32)code.byteAt(i) - (u32)'0');
        return v;
        }

    final bool mslIsDzCall(IRInsn* ip)
        {
        return ip != (IRInsn*)0 && ip.op().equals(String.withCString("Call")) && ip.ops().count() > (u32)0
               && ((IROperand*)ip.ops().get((u32)0)).kind() == (u8)OPK_SYM
               && ((IROperand*)ip.ops().get((u32)0)).name().equals(String.withCString("_xt_div_zero"));
        }

    // ── read-only tables ────────────────────────────────────────────────────
    // A helper may read a data global array of numeric scalars that no
    // function in the module writes and whose address never escapes: the
    // kernel's compiler then knows the values and embeds them as constant
    // data, rather than the runtime binding a buffer (#2161). A table too
    // large stays a buffer on the CPU-only path. As the reference.
    final bool mslTableElem(String* t)
        {
        if (t == (String*)0) return false;
        if (IRType.is(t, tyBool) || IRType.is(t, tyF64)) return false;
        return IRType.is(t, tyI8) || IRType.is(t, tyU8) || IRType.is(t, tyI16) || IRType.is(t, tyU16)
            || IRType.is(t, tyI32) || IRType.is(t, tyU32) || IRType.is(t, tyI64) || IRType.is(t, tyU64)
            || IRType.is(t, tyF32);
        }
    // An element's bytes from the symbol's static initialiser (zeros past
    // it): little-endian, `width` bytes at `index`.
    final u64 mslTableBits(IRSymbol* gs, u64 index, u32 width)
        {
        Array* d = gs.bytes();
        u64 off = index * (u64)width;
        u64 v = (u64)0;
        for (u32 k = (u32)0; k < width && k < (u32)8; k = k + (u32)1)
            if (d != (Array*)0 && off + (u64)k < (u64)d.count())
                v = v | (((u64)((Number*)d.get((u32)(off + (u64)k))).asU32()) << (u64)(8 * (u64)k));
        return v;
        }
    // Whether a holds s (a list of strings).
    static bool mslStrsHas(Array* a, String* s)
        {
        if (a == (Array*)0) return false;
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((String*)a.get(i)).equals(s)) return true;
        return false;
        }
    // The symbol of the global named nm, or 0.
    final IRSymbol* mslSymNamed(String* nm)
        {
        for (u32 q = (u32)0; q < _m.syms().count(); q = q + (u32)1)
            if (((IRSymbol*)_m.syms().get(q)).name().equals(nm))
                return (IRSymbol*)_m.syms().get(q);
        return (IRSymbol*)0;
        }
    // Whether no function of the module writes through, or lets escape, the
    // address of the global gs: every AddrOf of it is only element-indexed,
    // copied, or read as a scalar.
    final bool mslTableUntouched(IRSymbol* gs)
        {
        for (u32 fi = (u32)0; fi < _m.funcs().count(); fi = fi + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(fi);
            // The lowering's generated chunk accessor for the runtime's buffer
            // binding returns the address (it is not called when the table is
            // not bound, and never writes).
            if (f.name().hasSuffix(String.withCString("$gpuGlobal"))) continue;
            Map* taint = new Map();
            for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)f.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* ip = (IRInsn*)bb.insns().get(i);
                    bool refs = false;
                    for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)ip.ops().get(k);
                        if (o.kind() == (u8)OPK_SYM && o.name().equals(gs.name())) refs = true;
                        }
                    if (!refs) continue;
                    if (!ip.isOp(opAddrOf) || ip.res() == (IRValue*)0 || !mslIsPtr(ip.res().ty()) || ip.ops().count() != (u32)1)
                        return false;
                    taint.set((Hashable*)mslKey(ip.res()), (Object*)String.withCString("1"));
                    }
                }
            if (taint.count() == (u32)0) continue;
            bool changed = true;
            while (changed)
                {
                changed = false;
                for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                    {
                    IRBlock* bb = (IRBlock*)f.blocks().get(b);
                    for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                        {
                        IRInsn* ph = (IRInsn*)bb.phis().get(i);
                        for (u32 k = (u32)0; k < ph.ops().count(); k = k + (u32)1)
                            {
                            IROperand* o = (IROperand*)ph.ops().get(k);
                            if (o.kind() == (u8)OPK_USE && taint.get((Hashable*)mslKey(o.val())) != (Object*)0)
                                return false;
                            }
                        }
                    for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                        {
                        IRInsn* ip = (IRInsn*)bb.insns().get(i);
                        bool any = false;
                        for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
                            {
                            IROperand* o = (IROperand*)ip.ops().get(k);
                            if (o.kind() == (u8)OPK_USE && taint.get((Hashable*)mslKey(o.val())) != (Object*)0)
                                any = true;
                            }
                        if (!any) continue;
                        if (ip.isOp(opCopy) && ip.res() != (IRValue*)0 && ip.ops().count() == (u32)1)
                            {
                            if (!mslIsPtr(ip.res().ty())) return false;
                            if (taint.get((Hashable*)mslKey(ip.res())) == (Object*)0)
                                {
                                taint.set((Hashable*)mslKey(ip.res()), (Object*)String.withCString("1"));
                                changed = true;
                                }
                            continue;
                            }
                        if (ip.isOp(opElementAddr) && ip.res() != (IRValue*)0 && ip.ops().count() == (u32)2)
                            {
                            IROperand* a = (IROperand*)ip.ops().get((u32)0);
                            IROperand* x = (IROperand*)ip.ops().get((u32)1);
                            if (a.kind() == (u8)OPK_USE && taint.get((Hashable*)mslKey(a.val())) != (Object*)0 &&
                                !(x.kind() == (u8)OPK_USE && taint.get((Hashable*)mslKey(x.val())) != (Object*)0))
                                {
                                if (!mslIsPtr(ip.res().ty())) return false;
                                if (taint.get((Hashable*)mslKey(ip.res())) == (Object*)0)
                                    {
                                    taint.set((Hashable*)mslKey(ip.res()), (Object*)String.withCString("1"));
                                    changed = true;
                                    }
                                continue;
                                }
                            return false;
                            }
                        if (ip.isOp(opLoad) && ip.res() != (IRValue*)0 && ip.ops().count() >= (u32)1)
                            {
                            IROperand* a = (IROperand*)ip.ops().get((u32)0);
                            if (a.kind() == (u8)OPK_USE && taint.get((Hashable*)mslKey(a.val())) != (Object*)0)
                                {
                                if (mslIsPtr(ip.res().ty()) || IRType.is(ip.res().ty(), tyMem)) return false;
                                bool other = false;
                                for (u32 k = (u32)1; k < ip.ops().count(); k = k + (u32)1)
                                    {
                                    IROperand* o = (IROperand*)ip.ops().get(k);
                                    if (o.kind() == (u8)OPK_USE && taint.get((Hashable*)mslKey(o.val())) != (Object*)0)
                                        other = true;
                                    }
                                if (!other) continue;
                                }
                            return false;
                            }
                        return false;
                        }
                    }
                }
            }
        return true;
        }
    // Whether gs is a read-only table, and its array layout (0 if not).
    final IRLayout* mslTableLayout(IRSymbol* gs)
        {
        if (gs == (IRSymbol*)0 || gs.kind() != (u8)SYM_DATAGLOBAL || gs.isExtern() || gs.isVolatile() || gs.isTaskLocal())
            return (IRLayout*)0;
        IRLayout* l = self.mslLayoutOf(gs.dataType());
        if (l == (IRLayout*)0 || !l.isArray()) return (IRLayout*)0;
        String* et = l.elemType();
        if (!mslTableElem(et)) return (IRLayout*)0;
        u64 count = l.elemCount64();
        u32 ew = self.gpuBytes(et);
        if (count == (u64)0 || ew == (u32)0 || count > (u64)4096 || count > (u64)16384 / (u64)ew) return (IRLayout*)0;
        if (count > (u64)1 && l.offsetAt((u32)1) != ew) return (IRLayout*)0;
        if (l.size64() != count * (u64)ew) return (IRLayout*)0;
        Array* init = gs.bytes();
        if (init != (Array*)0 && (u64)init.count() > l.size64()) return (IRLayout*)0;
        if (!mslTableUntouched(gs)) return (IRLayout*)0;
        return l;
        }

    // Add to _mGlobals every read-only table of 1 KB or more a helper this
    // kernel calls, transitively, reads (#2161). As the reference.
    // SPIR-V and WGSL bind it as a read-only storage buffer instead of
    // embedding it (a per-workgroup copy was 2x slower on RADV and 12x on
    // WebGPU at 1024 entries).
    final void addLargeHelperTables(IRFunc* root)
        {
        if (_mGlobals == (Array*)0) _mGlobals = new Array();
        Array* seen = new Array();
        Array* queue = new Array();
        for (u32 b = (u32)0; b < root.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)root.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.isOp(opCall) && ip.ops().count() > (u32)0 && ((IROperand*)ip.ops().get((u32)0)).kind() == (u8)OPK_SYM)
                    {
                    String* sn = ((IROperand*)ip.ops().get((u32)0)).name();
                    if (sn.byteLength() > (u32)0 && !mslStrsHas(queue, sn)) queue.add((Object*)sn);
                    }
                }
            }
        u32 qi = (u32)0;
        while (qi < queue.count())
            {
            String* nm = (String*)queue.get(qi); qi = qi + (u32)1;
            if (mslStrsHas(seen, nm)) continue;
            seen.add((Object*)nm);
            IRFunc* fn = (IRFunc*)0;
            for (u32 k = (u32)0; k < _m.funcs().count(); k = k + (u32)1)
                if (((IRFunc*)_m.funcs().get(k)).name().equals(nm)) { fn = (IRFunc*)_m.funcs().get(k); break; }
            if (fn == (IRFunc*)0) continue;
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* ip = (IRInsn*)bb.insns().get(i);
                    if (ip.isOp(opAddrOf) && ip.res() != (IRValue*)0 && mslIsPtr(ip.res().ty()) &&
                        ip.ops().count() > (u32)0 && ((IROperand*)ip.ops().get((u32)0)).kind() == (u8)OPK_SYM)
                        {
                        IRSymbol* gs = self.mslSymNamed(((IROperand*)ip.ops().get((u32)0)).name());
                        IRLayout* tl = self.mslTableLayout(gs);
                        if (tl != (IRLayout*)0 && mslTableElem(mslPointee(ip.res().ty())) &&
                            IRType.tagOf(mslPointee(ip.res().ty())) == IRType.tagOf(tl.elemType()) &&
                            self.gpuBytes(mslPointee(ip.res().ty())) == self.gpuBytes(tl.elemType()) &&
                            tl.elemCount64() * (u64)self.gpuBytes(tl.elemType()) >= (u64)1024 &&
                            !mslStrsHas(_mGlobals, gs.name()))
                            _mGlobals.add((Object*)gs.name());
                        }
                    else if (ip.isOp(opCall) && ip.ops().count() > (u32)0 && ((IROperand*)ip.ops().get((u32)0)).kind() == (u8)OPK_SYM)
                        {
                        String* sn = ((IROperand*)ip.ops().get((u32)0)).name();
                        if (sn.byteLength() > (u32)0 && !mslStrsHas(seen, sn)) queue.add((Object*)sn);
                        }
                    }
                }
            }
        }

    final bool mslAnalyse(IRFunc* f)
        {
        _mTableOf = new Map();
        if (_mTables == (Array*)0) _mTables = new Array();
        if (!_mHelper)
            {
            _mArrOf = new Map();
            _mArrEl = new Map();
            _mArrSkip = new Map();
            _mArrUses = new Map();
            _mArrUsed = new Map();
            }
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.phis().get(i);
                if (ip.res() != (IRValue*)0) _mDef.set((Hashable*)mslKey(ip.res()), (Object*)ip);
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0) _mDef.set((Hashable*)mslKey(ip.res()), (Object*)ip);
                }
            }
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                String* op = ip.op();
                IRValue* r = ip.res();
                if (op.equals(String.withCString("FieldAddr")))
                    {
                    i64 k = mslSelfField(ip);
                    if (k >= (i64)0)
                        {
                        if (k >= (i64)_mObj.fieldCount()) { parBecause(String.withCString("it uses an operation its GPU version cannot express yet (IR op FieldAddr)")); return false; }
                        _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString("thread"));
                        }
                    else if (ip.ops().count() > (u32)0)
                        {
                        String* sp = mslSpaceOfOp((IROperand*)ip.ops().get((u32)0));
                        if (sp != (String*)0) _mSpace.set((Hashable*)mslKey(r), (Object*)sp);
                        }
                    }
                else if (op.equals(String.withCString("Load")))
                    {
                    if (r == (IRValue*)0 || !mslIsPtr(r.ty())) continue;
                    i64 k = mslSelfField(mslDefOf((IROperand*)ip.ops().get((u32)0)));
                    if (k <= (i64)0) { parBecause(String.withCString("it reads a pointer from memory, which its GPU version cannot follow")); return false; }
                    // An array reduction's array (:reduce(op a[])): updated
                    // with 32-bit atomics (mslArrCheck), not a captured array.
                    // An 8- or 16-bit one is 32-bit here already
                    // (parNarrowArrays); a 64-bit one stays on the CPU.
                    if (_mArrRed != (Map*)0 && _mArrRed.get((Hashable*)String.withI64(k)) != (Object*)0)
                        {
                        String* pe = mslPointee(r.ty());
                        if (!IRType.is(pe, tyU32) && !IRType.is(pe, tyI32))
                            {
                            String* w = String.withCString("its array reduction (:reduce(op a[])) is over ");
                            w.append(String.withU32(gpuBytes(pe) * (u32)8));
                            w.appendCString("-bit integers, and its GPU version takes 8-, 16- and 32-bit ones");
                            parBecause(w);
                            return false;
                            }
                        _mArrOf.set((Hashable*)mslKey(r), (Object*)String.withI64(k));
                        _mArrUsed.set((Hashable*)String.withI64(k), (Object*)String.withCString("1"));
                        _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString("device"));
                        continue;
                        }
                    _mBufs.set((Hashable*)String.withI64(k), (Object*)String.withCString("1"));
                    _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString(mslIsConst(k) ? "constant" : "device"));
                    _mBufOf.set((Hashable*)mslKey(r), (Object*)String.withI64(k));
                    }
                else if (op.equals(String.withCString("ElementAddr")) || op.equals(String.withCString("Bitcast")))
                    {
                    if (r != (IRValue*)0 && mslIsPtr(r.ty()) && ip.ops().count() > (u32)0)
                        {
                        String* sp = mslSpaceOfOp((IROperand*)ip.ops().get((u32)0));
                        if (sp != (String*)0) _mSpace.set((Hashable*)mslKey(r), (Object*)sp);
                        }
                    }
                else if (op.equals(String.withCString("Store")))
                    {
                    i64 k = mslSelfField(mslDefOf((IROperand*)ip.ops().get((u32)0)));
                    if (k > (i64)2) _mReds.set((Hashable*)String.withI64(k), (Object*)String.withCString("1"));
                    }
                else if (op.equals(String.withCString("AddrOf")))
                    {
                    // A work item's own array: a pinned frame value of
                    // scalars, a `thread` array in the kernel. Anything else
                    // in the frame stays on the CPU. As the reference.
                    if (ip.ops().count() > (u32)0 && ((IROperand*)ip.ops().get((u32)0)).kind() == (u8)OPK_USE && r != (IRValue*)0)
                        {
                        IRValue* pv = ((IROperand*)ip.ops().get((u32)0)).val();
                        IRPinned* pl = (IRPinned*)0;
                        for (u32 q = (u32)0; q < f.pinned().count(); q = q + (u32)1)
                            if (((IRPinned*)f.pinned().get(q)).val() == pv)
                                pl = (IRPinned*)f.pinned().get(q);
                        String* en = mslIsPtr(r.ty()) ? mslScalar(mslPointee(r.ty())) : (String*)0;
                        if (en == (String*)0 && _mAllowF64Locals && mslIsPtr(r.ty()) && IRType.is(mslPointee(r.ty()), tyF64))
                            en = String.withCString("double");
                        u32 ew = en != (String*)0 ? gpuBytes(mslPointee(r.ty())) : (u32)0;
                        u32 total = (u32)0;
                        if (pl != (IRPinned*)0 && IRType.isAgg(pl.ty()))
                            {
                            IRLayout* pll = self.layoutOfAgg(pl.ty());
                            if (pll != (IRLayout*)0)
                                total = pll.size();
                            }
                        if (pl == (IRPinned*)0 || en == (String*)0 || ew == (u32)0 || total == (u32)0 || total % ew != (u32)0)
                            { parBecause(String.withCString("it uses a local value its GPU version cannot place")); return false; }
                        // Numbered in the order first met, as the reference.
                        String* k = (String*)_mLocalIndex.get((Hashable*)mslKey(pv));
                        if (k == (String*)0)
                            {
                            k = String.withU32(_mLocalDecls.count());
                            _mLocalIndex.set((Hashable*)mslKey(pv), (Object*)k);
                            String* d = String.withCString("    thread ");
                            d.append(en); d.appendCString(" loc_"); d.append(k); d.appendCString("[");
                            d.append(String.withU32(total / ew)); d.appendCString("];\n");
                            _mLocalDecls.add((Object*)d);
                            // The PTX, WGSL and SPIR-V printers declare it from these.
                            _mLocalBytes.add((Object*)Number.withU32(total));
                            _mLocalElem.add((Object*)mslPointee(r.ty()));
                            }
                        _mLocalOf.set((Hashable*)mslKey(r), (Object*)k);
                        _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString("thread"));
                        continue;
                        }
                    // A static-init guard's parts (see _mSinit).
                    if (ip.ops().count() > (u32)0 && ((IROperand*)ip.ops().get((u32)0)).kind() == (u8)OPK_SYM && r != (IRValue*)0)
                        {
                        String* sn = ((IROperand*)ip.ops().get((u32)0)).name();
                        if (sn.hasPrefix(String.withCString("__sinit_")) || sn.hasPrefix(String.withCString("__sdata_")) || sn.hasSuffix(String.withCString("$init")))
                            {
                            _mSinit.set((Hashable*)mslKey(r), (Object*)String.withCString(sn.hasPrefix(String.withCString("__sinit_")) ? "1" : "0"));
                            _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString("thread"));
                            continue;
                            }
                        }
                    // A data global of scalars (an array, or one value): a
                    // device buffer. Anything else stays on the CPU.
                    if (ip.ops().count() == (u32)0 || ((IROperand*)ip.ops().get((u32)0)).kind() != (u8)OPK_SYM)
                        { parBecause(String.withCString("it uses an operation its GPU version cannot express yet (IR op AddrOf)")); return false; }
                    String* gn = ((IROperand*)ip.ops().get((u32)0)).name();
                    IRSymbol* gs = self.mslSymNamed(gn);
                    if (_mHelper)
                        {
                        // A read-only table: constant data in the kernel, no
                        // buffer from the host (#2161).
                        IRLayout* tl = self.mslTableLayout(gs);
                        if (tl != (IRLayout*)0 && r != (IRValue*)0 && mslIsPtr(r.ty()) &&
                            mslTableElem(mslPointee(r.ty())) &&
                            IRType.tagOf(mslPointee(r.ty())) == IRType.tagOf(tl.elemType()) &&
                            self.gpuBytes(mslPointee(r.ty())) == self.gpuBytes(tl.elemType()))
                            {
                            // A large table the kernel chose to bind as a
                            // storage buffer (addLargeHelperTables): the
                            // kernel-mode global path below (#2161).
                            if (mslStrsHas(_mGlobals, gn))
                                {
                                _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString("device"));
                                _mGlobalOf.set((Hashable*)mslKey(r), (Object*)gn);
                                continue;
                                }
                            bool have = false;
                            for (u32 q = (u32)0; q < _mTables.count(); q = q + (u32)1)
                                if (((String*)_mTables.get(q)).equals(gn)) have = true;
                            if (!have) _mTables.add((Object*)gn);
                            _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString("table"));
                            _mTableOf.set((Hashable*)mslKey(r), (Object*)gn);
                            continue;
                            }
                        String* w = String.withCString("it uses the global ");
                        w.append(parShown(gn));
                        parBecause(w);
                        return false;
                        }
                    // A string: the site a checked build's subscript check
                    // reports (`file:line:col`), or one the body names. Said
                    // as that, not as the literal's internal name. As the
                    // reference.
                    if (gs != (IRSymbol*)0 && gs.kind() == (u8)SYM_STRINGLIT && r != (IRValue*)0 && mslDzSiteOnly(f, r))
                        {
                        _mDz.set((Hashable*)mslKey(r), (Object*)mslDzCode(gs.bytes()));
                        // Site k, in the order the sites are met (#1926).
                        if (_mDzIdx.get((Hashable*)mslKey(r)) == (Object*)0)
                            {
                            _mDzIdx.set((Hashable*)mslKey(r), (Object*)Number.with(_mDzSites.count()));
                            _mDzSites.add(_mDz.get((Hashable*)mslKey(r)));
                            }
                        _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString("thread"));
                        _mUsesDz = true;
                        continue;
                        }
                    if (gs != (IRSymbol*)0 && gs.kind() == (u8)SYM_STRINGLIT)
                        {
                        parBecause(String.withCString(Lower.isCheckSite(gs.bytes())
                                       ? "it checks its subscripts (a -fbounds-check build), and its GPU version has no checks"
                                       : "it uses a string literal"));
                        return false;
                        }
                    if (gs == (IRSymbol*)0 || gs.kind() != (u8)SYM_DATAGLOBAL || r == (IRValue*)0 || !mslIsPtr(r.ty()) || mslScalar(mslPointee(r.ty())) == (String*)0)
                        {
                        String* w = String.withCString("it uses ");
                        w.append(parShown(gn));
                        bool dbl = r != (IRValue*)0 && mslIsPtr(r.ty()) && IRType.is(mslPointee(r.ty()), tyF64);
                        w.appendCString(dbl ? ", an array of double; the GPU holds arrays of float and integers" : ", which is not a global array of numbers");
                        parBecause(w);
                        return false;
                        }
                    bool have = false;
                    for (u32 q = (u32)0; q < _mGlobals.count(); q = q + (u32)1)
                        if (((String*)_mGlobals.get(q)).equals(gn)) have = true;
                    if (!have) _mGlobals.add((Object*)gn);
                    _mSpace.set((Hashable*)mslKey(r), (Object*)String.withCString("device"));
                    _mGlobalOf.set((Hashable*)mslKey(r), (Object*)gn);
                    }
                }
            }
        // Every pointer value but a phi needs a known space.
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0 && mslIsPtr(ip.res().ty()) && _mSpace.get((Hashable*)mslKey(ip.res())) == (Object*)0)
                    { parBecause(String.withCString("it uses a pointer its GPU version cannot place")); return false; }
                }
            }
        if (!_mHelper && _mArrOf.count() > (u32)0 && !mslArrCheck(f))
            {
            parBecause(String.withCString("its GPU version cannot express its array reduction's updates (a[k] op= x)"));
            return false;
            }
        return true;
        }

    // ── an array reduction in the Metal kernel (:reduce(op a[])) ──────────
    // The body may use the array only as a[k] = a[k] op x: an element
    // address taken from the loaded pointer, a load from it whose one use is
    // op, and a store of op's result (its one use) to the same element. The
    // store prints as one atomic (mslArrStore); the load and op print as
    // nothing. Anything else keeps the block on the CPU. As the reference.

    // The IR operation of an array reduction's operator.
    final String* mslArrOpName(u8 c)
        {
        if (c == (u8)'+') return String.withCString("Add");
        if (c == (u8)'|') return String.withCString("Or");
        if (c == (u8)'&') return String.withCString("And");
        return String.withCString("Xor");
        }
    // The decimal number in s from byte `at`.
    final i64 mslArrNum(String* s, u32 at)
        {
        i64 n = (i64)0;
        for (u32 q = at; q < s.byteLength() && s.byteAt(q) >= (u8)'0' && s.byteAt(q) <= (u8)'9'; q = q + (u32)1)
            n = n * (i64)10 + (i64)(s.byteAt(q) - (u8)'0');
        return n;
        }
    // A value's uses, outside debug records.
    final u32 mslArrUseCount(IRValue* v)
        {
        Object* n = _mArrUses.get((Hashable*)mslKey(v));
        return n != (Object*)0 ? ((Number*)n).asU32() : (u32)0;
        }
    final void mslArrCount(IROperand* o)
        {
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
            return;
        _mArrUses.set((Hashable*)mslKey(o.val()), (Object*)Number.withU32(mslArrUseCount(o.val()) + (u32)1));
        }
    // Two element addresses alike: one value, or the same index from the
    // same loaded pointer.
    final bool mslArrSame(IROperand* p, IROperand* q)
        {
        if (p.kind() != (u8)OPK_USE || q.kind() != (u8)OPK_USE || p.val() == (IRValue*)0 || q.val() == (IRValue*)0)
            return false;
        if (p.val().seq() == q.val().seq())
            return true;
        IRInsn* a = mslDefOf(p);
        IRInsn* b = mslDefOf(q);
        if (a == (IRInsn*)0 || b == (IRInsn*)0 || !a.isOp(opElementAddr) || !b.isOp(opElementAddr)
            || a.ops().count() < (u32)2 || b.ops().count() < (u32)2)
            return false;
        IROperand* a0 = (IROperand*)a.ops().get((u32)0);
        IROperand* b0 = (IROperand*)b.ops().get((u32)0);
        IROperand* a1 = (IROperand*)a.ops().get((u32)1);
        IROperand* b1 = (IROperand*)b.ops().get((u32)1);
        if (a0.kind() != (u8)OPK_USE || b0.kind() != (u8)OPK_USE || a0.val().seq() != b0.val().seq() || a1.kind() != b1.kind())
            return false;
        if (a1.kind() == (u8)OPK_USE)
            return a1.val().seq() == b1.val().seq();
        return a1.kind() == (u8)OPK_IMMI && a1.imm() == b1.imm();
        }
    // A store that is an update a[k] = a[k] op x: the field in _mArrK, the
    // load and op in _mArrLd and _mArrBin, x in _mArrX.
    final bool mslArrMatch(IRInsn* st)
        {
        if (st.ops().count() < (u32)2)
            return false;
        IROperand* a = (IROperand*)st.ops().get((u32)0);
        if (a.kind() != (u8)OPK_USE || a.val() == (IRValue*)0)
            return false;
        String* ks = (String*)_mArrEl.get((Hashable*)mslKey(a.val()));
        if (ks == (String*)0)
            return false;
        String* w = (String*)_mArrRed.get((Hashable*)ks);
        if (w == (String*)0 || w.byteLength() == (u32)0)
            return false;
        String* want = mslArrOpName(w.byteAt((u32)0));
        IRInsn* b = mslDefOf((IROperand*)st.ops().get((u32)1));
        if (b == (IRInsn*)0 || !b.op().equals(want) || b.ops().count() < (u32)2 || b.res() == (IRValue*)0)
            return false;
        for (u32 side = (u32)0; side < (u32)2; side = side + (u32)1)
            {
            IRInsn* ld = mslDefOf((IROperand*)b.ops().get(side));
            if (ld == (IRInsn*)0 || !ld.isOp(opLoad) || ld.ops().count() < 1 || ld.res() == (IRValue*)0)
                continue;
            if (!mslArrSame((IROperand*)ld.ops().get((u32)0), a))
                continue;
            if (mslArrUseCount(ld.res()) != (u32)1 || mslArrUseCount(b.res()) != (u32)1)
                return false;
            _mArrK = mslArrNum(ks, (u32)0);
            _mArrLd = ld.res();
            _mArrBin = b.res();
            _mArrX = (IROperand*)b.ops().get((u32)1 - side);
            return true;
            }
        return false;
        }
    // An array reduction's element count, from its word `<op>:<count>` (the
    // operator may be one byte or `min`/`max`, #143). As the reference's
    // XTParArrElems.
    final i64 mslArrElems(String* w)
        {
        u32 c = w.indexOfByte((u8)':');
        return c == (u32)$FFFFFFFF ? (i64)0 : self.mslArrNum(w, c + (u32)1);
        }

    // Whether the array reduction of field k keeps a min or a max (#143):
    // its word starts `min` or `max`.
    final bool mslArrIsMinMax(i64 k)
        {
        String* w = (String*)_mArrRed.get((Hashable*)String.withI64(k));
        return w != (String*)0 && w.byteLength() > (u32)2 && w.byteAt((u32)0) == (u8)'m';
        }

    // A min or max array reduction's update (#143): a store of x to one of
    // its elements. The parser made sure every store to such an array is the
    // body of `if (x cmp h[k]) h[k] = x`, so the store prints as one atomic
    // min or max of x (its test, and the load in it, print as they are: a
    // stale read only lets through an x that the atomic then weighs). The
    // field in _mArrK, x in _mArrX.
    final bool mslArrMinMaxStore(IRInsn* st)
        {
        if (st.ops().count() < (u32)2)
            return false;
        IROperand* a = (IROperand*)st.ops().get((u32)0);
        if (a.kind() != (u8)OPK_USE || a.val() == (IRValue*)0)
            return false;
        String* ks = (String*)_mArrEl.get((Hashable*)mslKey(a.val()));
        if (ks == (String*)0)
            return false;
        i64 k = mslArrNum(ks, (u32)0);
        if (!mslArrIsMinMax(k))
            return false;
        _mArrK = k;
        _mArrX = (IROperand*)st.ops().get((u32)1);
        return true;
        }

    final bool mslArrCheck(IRFunc* f)
        {
        // The element addresses, and every value's uses.
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.phis().get(i);
                for (u32 q = (u32)0; q < ip.ops().count(); q = q + (u32)1)
                    mslArrCount((IROperand*)ip.ops().get(q));
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.isOp(opDbgValue))
                    continue;
                for (u32 q = (u32)0; q < ip.ops().count(); q = q + (u32)1)
                    mslArrCount((IROperand*)ip.ops().get(q));
                if (ip.isOp(opElementAddr) && ip.res() != (IRValue*)0 && ip.ops().count() > 0)
                    {
                    IROperand* o = (IROperand*)ip.ops().get((u32)0);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && _mArrOf.get((Hashable*)mslKey(o.val())) != (Object*)0)
                        _mArrEl.set((Hashable*)mslKey(ip.res()), _mArrOf.get((Hashable*)mslKey(o.val())));
                    }
                }
            if (bb.term() != (IRInsn*)0)
                for (u32 q = (u32)0; q < bb.term().ops().count(); q = q + (u32)1)
                    mslArrCount((IROperand*)bb.term().ops().get(q));
            }
        // Each use of the array's pointer or of an element address is one
        // the kernel prints: the pointer indexed, an element loaded by an
        // update, an update's store.
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.phis().get(i);
                for (u32 q = (u32)0; q < ip.ops().count(); q = q + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(q);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0
                        && (_mArrOf.get((Hashable*)mslKey(o.val())) != (Object*)0 || _mArrEl.get((Hashable*)mslKey(o.val())) != (Object*)0))
                        return false;
                    }
                }
            if (bb.term() != (IRInsn*)0)
                for (u32 q = (u32)0; q < bb.term().ops().count(); q = q + (u32)1)
                    {
                    IROperand* o = (IROperand*)bb.term().ops().get(q);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0
                        && (_mArrOf.get((Hashable*)mslKey(o.val())) != (Object*)0 || _mArrEl.get((Hashable*)mslKey(o.val())) != (Object*)0))
                        return false;
                    }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                u16 op = ip.opc();
                if (op == opDbgValue)
                    continue;
                if (op == opStore && mslArrMatch(ip))
                    {
                    _mArrSkip.set((Hashable*)mslKey(_mArrLd), (Object*)String.withCString("1"));
                    _mArrSkip.set((Hashable*)mslKey(_mArrBin), (Object*)String.withCString("1"));
                    // The store's value is op's result; its address is the
                    // element's, which needs no check beyond the match.
                    continue;
                    }
                // A min or max update: the store, its value no element of
                // the array (#143).
                if (op == opStore && mslArrMinMaxStore(ip))
                    {
                    IROperand* xv = _mArrX;
                    if (xv.kind() == (u8)OPK_USE && xv.val() != (IRValue*)0
                        && (_mArrOf.get((Hashable*)mslKey(xv.val())) != (Object*)0 || _mArrEl.get((Hashable*)mslKey(xv.val())) != (Object*)0))
                        return false;
                    continue;
                    }
                for (u32 q = (u32)0; q < ip.ops().count(); q = q + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(q);
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                        continue;
                    bool base = _mArrOf.get((Hashable*)mslKey(o.val())) != (Object*)0;
                    bool elem = _mArrEl.get((Hashable*)mslKey(o.val())) != (Object*)0;
                    if (!base && !elem)
                        continue;
                    if (q == 0 && base && op == opElementAddr)
                        continue;
                    if (q == 0 && elem && op == opLoad)
                        continue;
                    return false;
                    }
                }
            }
        // And every element load is one an update replaces.
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (!ip.isOp(opLoad) || ip.res() == (IRValue*)0 || ip.ops().count() < 1)
                    continue;
                IROperand* o = (IROperand*)ip.ops().get((u32)0);
                String* lk = o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 ? (String*)_mArrEl.get((Hashable*)mslKey(o.val())) : (String*)0;
                // A min or max array's loads are its tests', printed as they
                // are (#143).
                if (lk != (String*)0 && _mArrSkip.get((Hashable*)mslKey(ip.res())) == (Object*)0 && !mslArrIsMinMax(mslArrNum(lk, (u32)0)))
                    return false;
                }
            }
        return true;
        }
    final String* sKey(u32 x) { return String.withU32(x); }
    final u32 sIndexOf(IRBlock* b)
        {
        String* ci = (String*)_mBlk.get((Hashable*)b.name());
        u32 v = (u32)0;
        if (ci != (String*)0)
            for (u32 i = (u32)0; i < ci.byteLength(); i = i + (u32)1)
                v = v * (u32)10 + (u32)(ci.byteAt(i) - (u8)'0');
        return v;
        }
    final bool sInLoop(i64 h, u32 w)
        {
        if (h < (i64)0) return false;
        Map* body = (Map*)_sLoop.get((Hashable*)sKey((u32)h));
        return body != (Map*)0 && body.get((Hashable*)sKey(w)) != (Object*)0;
        }
    final bool sIsHeader(u32 x) { return _sLoop.get((Hashable*)sKey(x)) != (Object*)0; }
    final i64 sRpo(u32 x) { return ((Number*)_sRpo.get(x)).asI64(); }
    final bool sPlan(IRFunc* f)
        {
        _sFn = f;
        u32 n = f.blocks().count();
        _sSucc = new Array();
        for (u32 u = (u32)0; u < n; u = u + (u32)1)
            {
            IRInsn* t = ((IRBlock*)f.blocks().get(u)).term();
            if (t == (IRInsn*)0) return false;
            u16 oc = t.opc();
            Array* ss = new Array();
            if (oc == opBranch)
                ss.add((Object*)Number.with(sIndexOf(((IROperand*)t.ops().get((u32)0)).blk())));
            else if (oc == opCondBranch)
                {
                ss.add((Object*)Number.with(sIndexOf(((IROperand*)t.ops().get((u32)1)).blk())));
                ss.add((Object*)Number.with(sIndexOf(((IROperand*)t.ops().get((u32)2)).blk())));
                }
            else if (oc != opReturn)
                return false;
            _sSucc.add((Object*)ss);
            }
        // Reverse postorder by an explicit DFS in successor order.
        Array* rpo = new Array();
        Array* state = new Array();
        for (u32 u = (u32)0; u < n; u = u + (u32)1) state.add((Object*)Number.with((u32)0));
        Array* stU = new Array();
        Array* stK = new Array();
        stU.add((Object*)Number.with((u32)0)); stK.add((Object*)Number.with((u32)0));
        state.set((u32)0, (Object*)Number.with((u32)1));
        while (stU.count() > (u32)0)
            {
            u32 top = stU.count() - (u32)1;
            u32 u = ((Number*)stU.get(top)).asU32();
            u32 k = ((Number*)stK.get(top)).asU32();
            Array* su = (Array*)_sSucc.get(u);
            if (k < su.count())
                {
                stK.set(top, (Object*)Number.with(k + (u32)1));
                u32 v = ((Number*)su.get(k)).asU32();
                if (((Number*)state.get(v)).asU32() == (u32)0)
                    {
                    state.set(v, (Object*)Number.with((u32)1));
                    stU.add((Object*)Number.with(v)); stK.add((Object*)Number.with((u32)0));
                    }
                continue;
                }
            state.set(u, (Object*)Number.with((u32)2));
            rpo.insert((u32)0, (Object*)Number.with(u));
            stU.removeAt(top); stK.removeAt(top);
            }
        _sRpo = new Array();
        for (u32 u = (u32)0; u < n; u = u + (u32)1) _sRpo.add((Object*)Number.with((i64)-1));
        for (u32 i = (u32)0; i < rpo.count(); i = i + (u32)1)
            _sRpo.set(((Number*)rpo.get(i)).asU32(), (Object*)Number.with((i64)i));
        // Back edges name the loop headers; a header's loop is every block that
        // reaches a back-edge source without passing the header.
        _sFwd = new Array();
        for (u32 u = (u32)0; u < n; u = u + (u32)1) _sFwd.add((Object*)Number.with((u32)0));
        _sLoop = new Map();
        _sExit = new Map();
        for (u32 u = (u32)0; u < n; u = u + (u32)1)
            {
            if (sRpo(u) < (i64)0) continue;
            Array* su = (Array*)_sSucc.get(u);
            for (u32 q = (u32)0; q < su.count(); q = q + (u32)1)
                {
                u32 v = ((Number*)su.get(q)).asU32();
                if (sRpo(v) > sRpo(u))
                    {
                    _sFwd.set(v, (Object*)Number.with(((Number*)_sFwd.get(v)).asU32() + (u32)1));
                    continue;
                    }
                Map* body = (Map*)_sLoop.get((Hashable*)sKey(v));
                if (body == (Map*)0)
                    {
                    body = new Map();
                    body.set((Hashable*)sKey(v), (Object*)sKey(v));
                    _sLoop.set((Hashable*)sKey(v), (Object*)body);
                    }
                Array* work = new Array();
                work.add((Object*)Number.with(u));
                while (work.count() > (u32)0)
                    {
                    u32 w = ((Number*)work.get(work.count() - (u32)1)).asU32();
                    work.removeAt(work.count() - (u32)1);
                    if (body.get((Hashable*)sKey(w)) != (Object*)0) continue;
                    body.set((Hashable*)sKey(w), (Object*)sKey(w));
                    for (u32 p = (u32)0; p < n; p = p + (u32)1)
                        {
                        Array* sp = (Array*)_sSucc.get(p);
                        for (u32 r = (u32)0; r < sp.count(); r = r + (u32)1)
                            if (((Number*)sp.get(r)).asU32() == w && sRpo(p) >= (i64)0)
                                work.add((Object*)Number.with(p));
                        }
                    }
                }
            }
        // Each loop leaves to one block. A loop that leaves to more than one
        // fits when each of the others only passes control on to that block
        // (one way in, an unconditional branch out), as the edge a `break`
        // takes does: those blocks join the loop, and their branch out is
        // printed as its `break`.
        for (u32 h = (u32)0; h < n; h = h + (u32)1)
            {
            if (!sIsHeader(h)) continue;
            Map* body = (Map*)_sLoop.get((Hashable*)sKey(h));
            Array* outs = new Array();
            for (u32 w = (u32)0; w < n; w = w + (u32)1)
                {
                if (!sInLoop((i64)h, w)) continue;
                Array* sw = (Array*)_sSucc.get(w);
                for (u32 q = (u32)0; q < sw.count(); q = q + (u32)1)
                    {
                    u32 v = ((Number*)sw.get(q)).asU32();
                    if (sInLoop((i64)h, v)) continue;
                    bool seen = false;
                    for (u32 k = (u32)0; k < outs.count(); k = k + (u32)1)
                        if (((Number*)outs.get(k)).asU32() == v) seen = true;
                    if (!seen) outs.add((Object*)Number.with(v));
                    }
                }
            if (outs.count() == (u32)0) return false;
            i64 exitTo = (i64)-1;
            if (outs.count() == (u32)1)
                exitTo = (i64)((Number*)outs.get((u32)0)).asU32();
            else
                {
                Array* pass = new Array();
                for (u32 k = (u32)0; k < outs.count(); k = k + (u32)1)
                    {
                    u32 x = ((Number*)outs.get(k)).asU32();
                    for (u32 g = (u32)0; g < n; g = g + (u32)1)
                        {
                        Array* sx = (Array*)_sSucc.get(x);
                        if (sIsHeader(x) || ((Number*)_sFwd.get(x)).asU32() != (u32)1
                            || sInLoop((i64)h, x) || sx.count() != (u32)1)
                            break;
                        pass.add((Object*)Number.with(x));
                        x = ((Number*)sx.get((u32)0)).asU32();
                        }
                    if (exitTo >= (i64)0 && exitTo != (i64)x) return false;
                    exitTo = (i64)x;
                    }
                for (u32 k = (u32)0; k < pass.count(); k = k + (u32)1)
                    {
                    String* pk = sKey(((Number*)pass.get(k)).asU32());
                    body.set((Hashable*)pk, (Object*)pk);
                    }
                }
            _sExit.set((Hashable*)sKey(h), (Object*)Number.with(exitTo));
            }
        // Immediate post-dominators, to a virtual exit (n) after every Return.
        _sIpdom = new Array();
        for (u32 u = (u32)0; u <= n; u = u + (u32)1) _sIpdom.add((Object*)Number.with((i64)-1));
        _sIpdom.set(n, (Object*)Number.with((i64)n));
        bool changed = true;
        while (changed)
            {
            changed = false;
            for (i64 i = (i64)rpo.count() - (i64)1; i >= (i64)0; i = i - (i64)1)
                {
                u32 u = ((Number*)rpo.get((u32)i)).asU32();
                Array* su = (Array*)_sSucc.get(u);
                Array* ss = su;
                if (su.count() == (u32)0) { ss = new Array(); ss.add((Object*)Number.with(n)); }
                i64 best = (i64)-1;
                for (u32 q = (u32)0; q < ss.count(); q = q + (u32)1)
                    {
                    u32 sv = ((Number*)ss.get(q)).asU32();
                    if (((Number*)_sIpdom.get(sv)).asI64() < (i64)0) continue;
                    if (best < (i64)0) best = (i64)sv;
                    else best = (i64)sPdomMeet((u32)best, sv, n);
                    }
                if (best >= (i64)0 && ((Number*)_sIpdom.get(u)).asI64() != best)
                    {
                    _sIpdom.set(u, (Object*)Number.with(best));
                    changed = true;
                    }
                }
            }
        return true;
        }
    final u32 sPdomMeet(u32 a, u32 b, u32 n)
        {
        Map* up = new Map();
        u32 x = a;
        for (u32 g = (u32)0; g <= n + (u32)1; g = g + (u32)1)
            {
            up.set((Hashable*)sKey(x), (Object*)sKey(x));
            i64 nx = ((Number*)_sIpdom.get(x)).asI64();
            if (x == n || nx < (i64)0) break;
            x = (u32)nx;
            }
        x = b;
        for (u32 g = (u32)0; g <= n + (u32)1; g = g + (u32)1)
            {
            if (up.get((Hashable*)sKey(x)) != (Object*)0) return x;
            i64 nx = ((Number*)_sIpdom.get(x)).asI64();
            if (x == n || nx < (i64)0) break;
            x = (u32)nx;
            }
        return n;
        }

    // A struct type whose fields are all one number type, packed: that
    // type (U32 for a struct of mixed 4-byte numbers), else 0.
    final String* parFlatField(String* t)
        {
        IRLayout* l = mslLayoutOf(t);
        if (l == (IRLayout*)0 || l.fieldCount() == (u32)0)
            return (String*)0;
        String* ft = l.typeAt((u32)0);
        u32 w = gpuBytes(ft);
        if (mslScalar(ft) == (String*)0 || w == (u32)0 || l.size() != w * l.fieldCount())
            return (String*)0;
        bool mixed = false;
        for (u32 k = (u32)0; k < l.fieldCount(); k = k + (u32)1)
            {
            if (l.offsetAt(k) != w * k)
                return (String*)0;
            if (!l.typeAt(k).equals(ft))
                {
                // A struct mixing 4-byte numbers (int id; float m) is an array
                // of 32-bit words to a kernel; each field that is not a U32
                // is reinterpreted where it is read or written (see
                // parWordStructs).
                if (w != (u32)4 || gpuBytes(l.typeAt(k)) != (u32)4 || mslScalar(l.typeAt(k)) == (String*)0
                    || IRType.is(l.typeAt(k), tyBool))
                    return (String*)0;
                mixed = true;
                }
            }
        if (mixed)
            {
            if (IRType.is(ft, tyBool))
                return (String*)0;
            return String.withCString("U32");
            }
        return ft;
        }

    // The word a kernel holds an array of structs of type t in
    // (parWordStructs): the struct's number type (parFlatField), else an
    // unsigned word as wide as its widest field, up to 32 bits. 0 when a
    // field is not a number (a pointer, an object) or t is not a struct.
    final String* parWordOf(String* t)
        {
        String* fe = self.parFlatField(t);
        if (fe != (String*)0)
            return fe;
        IRLayout* l = self.mslLayoutOf(t);
        if (l == (IRLayout*)0 || l.isArray() || l.fieldCount() == (u32)0)
            return (String*)0;
        u32 mw = self.parLeafWidth(t, (u32)0);
        if (mw == (u32)0)
            return (String*)0;
        u32 w = mw > (u32)4 ? (u32)4 : mw;
        if (l.size() % w != (u32)0)
            return (String*)0;
        return String.withCString(w == (u32)4 ? "U32" : w == (u32)2 ? "U16" : "U8");
        }

    // The widest number in t (a number, or a struct or array of them), 0
    // when it holds anything else.
    final u32 parLeafWidth(String* t, u32 depth)
        {
        if (t == (String*)0 || depth > (u32)8)
            return (u32)0;
        if (self.parLeaf(t))
            return self.gpuBytes(t);
        IRLayout* l = self.mslLayoutOf(t);
        if (l == (IRLayout*)0 || l.fieldCount() == (u32)0)
            return (u32)0;
        if (l.isArray())
            return self.parLeafWidth(l.elemType(), depth + (u32)1);
        u32 mw = (u32)0;
        for (u32 k = (u32)0; k < l.fieldCount(); k = k + (u32)1)
            {
            u32 w = self.parLeafWidth(l.typeAt(k), depth + (u32)1);
            if (w == (u32)0)
                return (u32)0;
            if (w > mw)
                mw = w;
            }
        return mw;
        }

    // A number a struct's field may hold in a kernel's words.
    final bool parLeaf(String* t)
        {
        return t != (String*)0 && (self.mslScalar(t) != (String*)0 || IRType.is(t, tyF64));
        }

    final void parBecause(String* why)
        {
        if (_mWhy == (String*)0)
            _mWhy = why;
        }

    // The reason an instruction could not be printed.
    final String* parWhyFor(IRInsn* ip, bool ptx)
        {
        if (ip.isOp(opCall) && ip.ops().count() > 0 && ((IROperand*)ip.ops().get(0)).kind() == OPK_SYM)
            {
            String* callee = ((IROperand*)ip.ops().get((u32)0)).name();
            String* m = self.ptxMathName(callee);
            bool tr = m.equals(self.ptxS("sin")) || m.equals(self.ptxS("cos")) || m.equals(self.ptxS("exp")) || m.equals(self.ptxS("ln")) || m.equals(self.ptxS("log")) || m.equals(self.ptxS("pow"));
            if (ptx && tr)
                {
                String* w = String.withCString("it calls ");
                w.append(parShown(callee));
                w.appendCString(_mFast ? " on a double, which this GPU has in a fast form only for float" : ", which this GPU has only in an approximate form, and the block's goal is accuracy");
                return w;
                }
            return parCallFailed(callee, (String*)0);
            }
        if (!ptx && ip.res() != (IRValue*)0 && IRType.is(ip.res().ty(), tyF64))
            return String.withCString("it uses double, which Apple GPUs do not have");
        // Named, so the warning says what to change (astronomancy, 2026-10-24). As the reference.
        String* w = String.withCString("it uses an operation its GPU version cannot express yet (IR op ");
        w.append(ip.op());
        w.appendCString(")");
        return w;
        }

    // A call that could not be printed: the helper's own reason, when there is one.
    final String* parCallFailed(String* callee, String* helperWhy)
        {
        String* w = String.withCString("it calls ");
        w.append(parShown(callee));
        w.appendCString(", which cannot run on the GPU");
        if (helperWhy != (String*)0)
            {
            w.appendCString(" (");
            w.append(helperWhy);
            w.appendCString(")");
            }
        return w;
        }

    // Whether an address is a static-init flag (see _mSinit).
    final bool parSinitFlag(IROperand* op)
        {
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0) return false;
        String* k = (String*)_mSinit.get((Hashable*)mslKey(op.val()));
        return k != (String*)0 && k.equals(String.withCString("1"));
        }

    final String* parShown(String* n)
        {
        // A capture renamed for the block's own names (`__par_lo`) is shown
        // as the source spells it. As the reference.
        if (n.hasPrefix(String.withCString("__par_")) && n.byteLength() > (u32)6)
            n = n.substringFromByte((u32)6);
        String* out = String.withCString("");
        for (u32 i = (u32)0; i < n.byteLength(); i = i + (u32)1)
            {
            u8 c = n.byteAt(i);
            if (i > (u32)0 && c == (u8)'_' && i + (u32)1 < n.byteLength() && n.byteAt(i + (u32)1) == (u8)'_')
                break;
            out.appendByte(c == (u8)'$' ? (u8)'.' : c);
            }
        return out;
        }
    }
