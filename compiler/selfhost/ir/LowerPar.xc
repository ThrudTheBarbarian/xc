// LowerPar.xc — `par` blocks: the subset check, and each block's kernels printed and filled into its placeholder.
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
#import <LowerParLanes>
#import <LowerParPtx>
#import <LowerParSpirv>
#import <LowerParWgsl>

// A matrix product, one element of C per work item (T4b): the ` mm=…` word
// on every kernel's header line, or "". As the reference's XTParMatMulWords
// (XTIRParCheck.m), which says what the word holds; read from the function as
// lowered, before any pass.
class ParMMScan
    {
    Map* _def;          // IRValue -> its defining instruction
    IRValue* _self;
    IRLayout* _lay;
    Lower* _low;
    IRValue* _kv;
    IRValue* _iv;
    String* _W;
    String* _H;
    bool _yWraps;
    bool _haveY;

    IRInsn* defOf(IROperand* o)
        {
        if (o == (IROperand*)0 || o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
            return (IRInsn*)0;
        return (IRInsn*)_def.get((Hashable*)o.val());
        }

    IROperand* strip(IROperand* o)
        {
        while (o.kind() == (u8)OPK_USE)
            {
            IRInsn* d = defOf(o);
            if (d == (IRInsn*)0 || d.ops().count() != (u32)1 || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_USE
                || !(d.isOp(opZExt) || d.isOp(opSExt) || d.isOp(opTrunc) || d.isOp(opBitcast)))
                break;
            o = (IROperand*)d.ops().get((u32)0);
            }
        return o;
        }

    // An integer constant in [0, 2^31 - 1), or -1.
    i64 constOf(IROperand* o)
        {
        o = strip(o);
        i64 v = (i64)-1;
        if (o.kind() == (u8)OPK_IMMI)
            v = o.imm();
        IRInsn* d = defOf(o);
        if (d != (IRInsn*)0 && d.isOp(opConst) && d.ops().count() == (u32)1
            && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_IMMI)
            v = ((IROperand*)d.ops().get((u32)0)).imm();
        return v >= (i64)0 && v < (i64)2147483647 ? v : (i64)-1;
        }

    // The field number k of `Load (FieldAddr self, #k)`, or -1.
    i64 fieldLoaded(IROperand* o)
        {
        IRInsn* ld = defOf(o);
        if (ld == (IRInsn*)0 || !ld.isOp(opLoad) || ld.ops().count() < (u32)1)
            return (i64)-1;
        IRInsn* fa = defOf((IROperand*)ld.ops().get((u32)0));
        if (fa == (IRInsn*)0 || !fa.isOp(opFieldAddr) || fa.ops().count() < (u32)2)
            return (i64)-1;
        IROperand* b = (IROperand*)fa.ops().get((u32)0);
        IROperand* n = (IROperand*)fa.ops().get((u32)1);
        if (b.kind() != (u8)OPK_USE || b.val() != _self || n.kind() != (u8)OPK_IMMI)
            return (i64)-1;
        i64 k = n.imm();
        return k >= (i64)0 && k < (i64)_lay.fieldCount() ? k : (i64)-1;
        }

    static u32 intWidth(String* t)
        {
        if (t.equals(String.withCString("I32")) || t.equals(String.withCString("U32")))
            return (u32)4;
        if (t.equals(String.withCString("I64")) || t.equals(String.withCString("U64")))
            return (u32)8;
        return (u32)0;
        }

    // `@<offset>.<width>` for a captured integer, a decimal for a constant, or 0.
    String* scalarOf(IROperand* o)
        {
        o = strip(o);
        i64 c = constOf(o);
        if (c >= (i64)0)
            return String.withI64(c);
        i64 k = fieldLoaded(o);
        if (k < (i64)0)
            return (String*)0;
        u32 w = ParMMScan.intWidth(defOf(o).res().ty());
        if (w == (u32)0)
            return (String*)0;
        String* s = String.withCString("@");
        s.append(String.withU32(_lay.offsetAt((u32)k)));
        s.appendCString(".");
        s.append(String.withU32(w));
        return s;
        }

    bool gridFrom(IROperand* i, IROperand* w, IROperand* h, bool y)
        {
        i = strip(i);
        String* ws = scalarOf(w);
        String* hs = h != (IROperand*)0 ? scalarOf(h) : (String*)0;
        if (i.kind() != (u8)OPK_USE || ws == (String*)0 || (h != (IROperand*)0 && hs == (String*)0))
            return false;
        IRInsn* p = defOf(i);
        if (p == (IRInsn*)0 || !p.isOp(opPhi))
            return false;
        if (_iv != (IRValue*)0 && (_iv != i.val() || !_W.equals(ws)))
            return false;
        _iv = i.val();
        _W = ws;
        if (y)
            {
            if (_haveY && (_yWraps != (h != (IROperand*)0) || (h != (IROperand*)0 && !_H.equals(hs))))
                return false;
            _haveY = true;
            _yWraps = h != (IROperand*)0;
            _H = hs;
            }
        return true;
        }

    // 'k', 'x' or 'y', else 0.
    u8 varOf(IROperand* o)
        {
        o = strip(o);
        if (o.kind() != (u8)OPK_USE)
            return (u8)0;
        if (o.val() == _kv)
            return (u8)'k';
        IRInsn* d = defOf(o);
        if (d != (IRInsn*)0 && d.isOp(opURem) && d.ops().count() == (u32)2)
            {
            IRInsn* q = defOf(strip((IROperand*)d.ops().get((u32)0)));
            if (q != (IRInsn*)0 && q.isOp(opUDiv) && q.ops().count() == (u32)2)
                return gridFrom((IROperand*)q.ops().get((u32)0), (IROperand*)q.ops().get((u32)1),
                                (IROperand*)d.ops().get((u32)1), true) ? (u8)'y' : (u8)0;
            return gridFrom((IROperand*)d.ops().get((u32)0), (IROperand*)d.ops().get((u32)1), (IROperand*)0, false)
                       ? (u8)'x' : (u8)0;
            }
        if (d != (IRInsn*)0 && d.isOp(opUDiv) && d.ops().count() == (u32)2)
            return gridFrom((IROperand*)d.ops().get((u32)0), (IROperand*)d.ops().get((u32)1), (IROperand*)0, true)
                       ? (u8)'y' : (u8)0;
        return (u8)0;
        }

    static String* key(u8 c)
        {
        String* s = new String();
        s.appendByte(c);
        return s;
        }

    // An index as an offset plus x, y and k each times a scalar, into terms.
    bool linear(IROperand* o, Map* terms)
        {
        o = strip(o);
        u8 v = varOf(o);
        if (v != (u8)0)
            {
            if (terms.get((Hashable*)ParMMScan.key(v)) != (Object*)0)
                return false;
            terms.set((Hashable*)ParMMScan.key(v), (Object*)String.withCString("1"));
            return true;
            }
        String* s = scalarOf(o);
        if (s != (String*)0)
            {
            if (terms.get((Hashable*)ParMMScan.key((u8)'o')) != (Object*)0)
                return false;
            terms.set((Hashable*)ParMMScan.key((u8)'o'), (Object*)s);
            return true;
            }
        IRInsn* d = defOf(o);
        if (d == (IRInsn*)0 || d.ops().count() != (u32)2)
            return false;
        IROperand* a = (IROperand*)d.ops().get((u32)0);
        IROperand* b = (IROperand*)d.ops().get((u32)1);
        if (d.isOp(opAdd))
            return linear(a, terms) && linear(b, terms);
        u8 v0 = varOf(a);
        u8 v1 = varOf(b);
        String* scale = (String*)0;
        u8 var = (u8)0;
        if (d.isOp(opMul))
            {
            if (v0 != (u8)0 && v1 == (u8)0)
                {
                var = v0;
                scale = scalarOf(b);
                }
            else if (v1 != (u8)0 && v0 == (u8)0)
                {
                var = v1;
                scale = scalarOf(a);
                }
            }
        else if (d.isOp(opShl) && v0 != (u8)0)
            {
            i64 n = constOf(b);
            var = v0;
            scale = n >= (i64)0 && n < (i64)31 ? String.withI64((i64)1 << n) : (String*)0;
            }
        if (var == (u8)0 || scale == (String*)0)
            return false;
        if (terms.get((Hashable*)ParMMScan.key(var)) != (Object*)0)
            return false;
        terms.set((Hashable*)ParMMScan.key(var), (Object*)scale);
        return true;
        }

    // The pointer field an element address is into, its index as terms, or -1.
    i64 array(IROperand* addr, String* fk, Map* terms)
        {
        IRInsn* ea = defOf(addr);
        if (ea == (IRInsn*)0 || !ea.isOp(opElementAddr) || ea.ops().count() != (u32)2)
            return (i64)-1;
        i64 k = fieldLoaded((IROperand*)ea.ops().get((u32)0));
        if (k < (i64)0)
            return (i64)-1;
        String* pt = _low.mslPointee(_lay.typeAt((u32)k));
        if (pt == (String*)0 || !pt.equals(fk))
            return (i64)-1;
        return linear((IROperand*)ea.ops().get((u32)1), terms) ? k : (i64)-1;
        }

    static String* term(Map* t, u8 c)
        {
        Object* v = t.get((Hashable*)ParMMScan.key(c));
        return v != (Object*)0 ? (String*)v : String.withCString("0");
        }

    static bool has(Map* t, u8 c)
        {
        return t.get((Hashable*)ParMMScan.key(c)) != (Object*)0;
        }

    static String* words(Lower* low, IRFunc* f)
        {
        String* none = String.withCString("");
        if (f.params().count() == (u32)0)
            return none;
        IRValue* selfV = (IRValue*)f.params().get((u32)0);
        String* pointee = low.mslPointee(selfV.ty());
        IRLayout* lay = pointee != (String*)0 && IRType.isAgg(pointee) ? low.layoutOfAgg(pointee) : (IRLayout*)0;
        if (lay == (IRLayout*)0 || lay.fieldCount() < (u32)3)
            return none;
        ParMMScan* m = new ParMMScan();
        m._def = new Map();
        m._self = selfV;
        m._lay = lay;
        m._low = low;
        Map* blockOf = new Map();
        IRInsn* store = (IRInsn*)0;
        IRBlock* storeBlk = (IRBlock*)0;
        u32 stores = (u32)0;
        u32 conds = (u32)0;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            Array* all = new Array();
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                all.add(bb.phis().get(i));
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                all.add(bb.insns().get(i));
            if (bb.term() != (IRInsn*)0)
                all.add((Object*)bb.term());
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)all.get(i);
                if (ip.isOp(opStore))
                    {
                    stores = stores + (u32)1;
                    store = ip;
                    storeBlk = bb;
                    }
                else if (ip.isOp(opCondBranch))
                    conds = conds + (u32)1;
                else if (!(ip.isOp(opPhi) || ip.isOp(opConst) || ip.isOp(opFieldAddr) || ip.isOp(opLoad) || ip.isOp(opElementAddr)
                           || ip.isOp(opZExt) || ip.isOp(opSExt) || ip.isOp(opTrunc) || ip.isOp(opBitcast) || ip.isOp(opAdd)
                           || ip.isOp(opMul) || ip.isOp(opShl) || ip.isOp(opURem) || ip.isOp(opUDiv) || ip.isOp(opFMul)
                           || ip.isOp(opFAdd) || ip.isOp(opICmp) || ip.isOp(opBranch) || ip.isOp(opReturn) || ip.isOp(opFpExt)))
                    return none;
                if (ip.res() != (IRValue*)0)
                    {
                    m._def.set((Hashable*)ip.res(), (Object*)ip);
                    blockOf.set((Hashable*)ip.res(), (Object*)bb);
                    }
                }
            }
        if (stores != (u32)1 || conds != (u32)2 || store.ops().count() != (u32)3
            || ((IROperand*)store.ops().get((u32)1)).kind() != (u8)OPK_USE)
            return none;
        // The stored value: the k loop's sum, a phi of +0.0 and the add.
        IRInsn* sPhi = m.defOf((IROperand*)store.ops().get((u32)1));
        if (sPhi == (IRInsn*)0 || !sPhi.isOp(opPhi) || sPhi.ops().count() != (u32)4 || sPhi.res() == (IRValue*)0)
            return none;
        String* fk = sPhi.res().ty();
        bool f64 = fk.equals(String.withCString("F64"));
        if (!f64 && !fk.equals(String.withCString("F32")))
            return none;
        IRBlock* zBlk = (IRBlock*)0;
        IRBlock* lBlk = (IRBlock*)0;
        IRInsn* fadd = (IRInsn*)0;
        String* zeroHex = String.withCString("0000000000000000");
        for (u32 q = (u32)0; q < (u32)4; q = q + (u32)2)
            {
            IROperand* v = (IROperand*)sPhi.ops().get(q + (u32)1);
            IRInsn* d = m.defOf(v);
            bool zero = false;
            // `double s = 0.0` is the f32 constant widened.
            IRInsn* z = d;
            if (z != (IRInsn*)0 && z.isOp(opFpExt) && z.res() != (IRValue*)0 && z.res().ty().equals(fk) && z.ops().count() == (u32)1
                && ((IROperand*)z.ops().get((u32)0)).kind() == (u8)OPK_USE)
                z = m.defOf((IROperand*)z.ops().get((u32)0));
            if (v.kind() == (u8)OPK_IMMF)
                zero = v.fpHex().equals(zeroHex);
            else if (z != (IRInsn*)0 && z.isOp(opConst) && z.res() != (IRValue*)0 && (z != d || z.res().ty().equals(fk))
                     && z.ops().count() == (u32)1)
                {
                IROperand* c = (IROperand*)z.ops().get((u32)0);
                zero = c.kind() == (u8)OPK_IMMF && c.fpHex().equals(zeroHex);
                }
            if (zero && zBlk == (IRBlock*)0)
                zBlk = ((IROperand*)sPhi.ops().get(q)).blk();
            else if (d != (IRInsn*)0 && d.isOp(opFAdd) && fadd == (IRInsn*)0)
                {
                fadd = d;
                lBlk = ((IROperand*)sPhi.ops().get(q)).blk();
                }
            }
        if (zBlk == (IRBlock*)0 || fadd == (IRInsn*)0 || fadd.ops().count() != (u32)2)
            return none;
        IROperand* prod = (IROperand*)0;
        for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1)
            {
            IROperand* a = (IROperand*)fadd.ops().get(q);
            IROperand* b = (IROperand*)fadd.ops().get((u32)1 - q);
            if (a.kind() == (u8)OPK_USE && a.val() == sPhi.res() && b.kind() == (u8)OPK_USE)
                prod = b;
            }
        IRInsn* mul = prod != (IROperand*)0 ? m.defOf(prod) : (IRInsn*)0;
        if (mul == (IRInsn*)0 || !mul.isOp(opFMul) || mul.ops().count() != (u32)2 || mul.res() == (IRValue*)0
            || !mul.res().ty().equals(fk))
            return none;
        IRInsn* ld0 = m.defOf((IROperand*)mul.ops().get((u32)0));
        IRInsn* ld1 = m.defOf((IROperand*)mul.ops().get((u32)1));
        if (ld0 == (IRInsn*)0 || !ld0.isOp(opLoad) || ld0.res() == (IRValue*)0 || !ld0.res().ty().equals(fk) || ld0.ops().count() < (u32)1
            || ld1 == (IRInsn*)0 || !ld1.isOp(opLoad) || ld1.res() == (IRValue*)0 || !ld1.res().ty().equals(fk) || ld1.ops().count() < (u32)1)
            return none;
        // The k loop.
        IRBlock* H = (IRBlock*)blockOf.get((Hashable*)sPhi.res());
        if (H == (IRBlock*)0 || H.phis().count() != (u32)2)
            return none;
        IRInsn* kPhi = (IRInsn*)H.phis().get((u32)0) == sPhi ? (IRInsn*)H.phis().get((u32)1) : (IRInsn*)H.phis().get((u32)0);
        if (kPhi.ops().count() != (u32)4)
            return none;
        IROperand* kInit = (IROperand*)0;
        IROperand* kNext = (IROperand*)0;
        for (u32 q = (u32)0; q < (u32)4; q = q + (u32)2)
            {
            IRBlock* from = ((IROperand*)kPhi.ops().get(q)).blk();
            if (from == zBlk)
                kInit = (IROperand*)kPhi.ops().get(q + (u32)1);
            else if (from == lBlk)
                kNext = (IROperand*)kPhi.ops().get(q + (u32)1);
            }
        if (kInit == (IROperand*)0 || kNext == (IROperand*)0 || m.constOf(kInit) != (i64)0)
            return none;
        m._kv = kPhi.res();
        IRInsn* inc = m.defOf(m.strip(kNext));
        if (inc == (IRInsn*)0 || !inc.isOp(opAdd) || inc.ops().count() != (u32)2)
            return none;
        bool incOk = false;
        for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1)
            {
            IROperand* a = m.strip((IROperand*)inc.ops().get(q));
            if (a.kind() == (u8)OPK_USE && a.val() == m._kv && m.constOf((IROperand*)inc.ops().get((u32)1 - q)) == (i64)1)
                incOk = true;
            }
        IRInsn* br = H.term();
        if (!incOk || br == (IRInsn*)0 || !br.isOp(opCondBranch) || br.ops().count() != (u32)3
            || ((IROperand*)br.ops().get((u32)0)).kind() != (u8)OPK_USE || ((IROperand*)br.ops().get((u32)1)).blk() != lBlk
            || ((IROperand*)br.ops().get((u32)2)).blk() != storeBlk)
            return none;
        IRInsn* cmp = m.defOf((IROperand*)br.ops().get((u32)0));
        if (cmp == (IRInsn*)0 || !cmp.isOp(opICmp) || cmp.ops().count() != (u32)2 || cmp.pred() == (String*)0
            || !(cmp.pred().equals(String.withCString("ULT")) || cmp.pred().equals(String.withCString("SLT"))))
            return none;
        IROperand* c0 = m.strip((IROperand*)cmp.ops().get((u32)0));
        String* K = m.scalarOf((IROperand*)cmp.ops().get((u32)1));
        IRInsn* back = lBlk.term();
        if (c0.kind() != (u8)OPK_USE || c0.val() != m._kv || K == (String*)0 || back == (IRInsn*)0 || !back.isOp(opBranch)
            || back.ops().count() != (u32)1 || ((IROperand*)back.ops().get((u32)0)).blk() != H)
            return none;
        // The three arrays and their indices.
        Map* P = new Map();
        Map* Q = new Map();
        Map* C = new Map();
        i64 fp = m.array((IROperand*)ld0.ops().get((u32)0), fk, P);
        i64 fq = m.array((IROperand*)ld1.ops().get((u32)0), fk, Q);
        i64 fc = m.array((IROperand*)store.ops().get((u32)0), fk, C);
        if (fp < (i64)0 || fq < (i64)0 || fc < (i64)0 || m._iv == (IRValue*)0)
            return none;
        if (ParMMScan.has(P, (u8)'x') && !ParMMScan.has(Q, (u8)'x'))
            {
            Map* tm = P;
            P = Q;
            Q = tm;
            i64 tf = fp;
            fp = fq;
            fq = tf;
            }
        if (ParMMScan.has(P, (u8)'x') || ParMMScan.has(Q, (u8)'y') || !ParMMScan.has(P, (u8)'k') || !ParMMScan.has(Q, (u8)'k')
            || ParMMScan.has(C, (u8)'k') || !ParMMScan.has(C, (u8)'x') || !ParMMScan.has(C, (u8)'y') || fc == fp || fc == fq)
            return none;
        // The work item's counter starts at the run's lo and steps by one.
        IRInsn* ivPhi = (IRInsn*)m._def.get((Hashable*)m._iv);
        if (ivPhi == (IRInsn*)0 || ivPhi.ops().count() != (u32)4)
            return none;
        bool fromLo = false;
        bool steps = false;
        for (u32 q = (u32)0; q < (u32)4; q = q + (u32)2)
            {
            IROperand* v = m.strip((IROperand*)ivPhi.ops().get(q + (u32)1));
            if (m.fieldLoaded(v) == (i64)1)
                fromLo = true;
            IRInsn* a = m.defOf(v);
            if (a != (IRInsn*)0 && a.isOp(opAdd) && a.ops().count() == (u32)2)
                for (u32 r = (u32)0; r < (u32)2; r = r + (u32)1)
                    {
                    IROperand* x = m.strip((IROperand*)a.ops().get(r));
                    if (x.kind() == (u8)OPK_USE && x.val() == m._iv && m.constOf((IROperand*)a.ops().get((u32)1 - r)) == (i64)1)
                        steps = true;
                    }
            }
        if (!fromLo || !steps)
            return none;
        String* w = String.withCString(" mm=");
        w.append(String.withU32(f64 ? (u32)8 : (u32)4));
        w.appendCString(",");
        w.append(String.withU32(lay.offsetAt((u32)fp)));
        w.appendCString(",");
        w.append(String.withU32(lay.offsetAt((u32)fq)));
        w.appendCString(",");
        w.append(String.withU32(lay.offsetAt((u32)fc)));
        w.appendCString(",");
        w.append(m._W);
        w.appendCString(",");
        w.append(m._yWraps ? m._H : String.withCString("-"));
        w.appendCString(",");
        w.append(K);
        String* parts[9];
        parts[0] = ParMMScan.term(P, (u8)'o');
        parts[1] = ParMMScan.term(P, (u8)'y');
        parts[2] = ParMMScan.term(P, (u8)'k');
        parts[3] = ParMMScan.term(Q, (u8)'o');
        parts[4] = ParMMScan.term(Q, (u8)'k');
        parts[5] = ParMMScan.term(Q, (u8)'x');
        parts[6] = ParMMScan.term(C, (u8)'o');
        parts[7] = ParMMScan.term(C, (u8)'y');
        parts[8] = ParMMScan.term(C, (u8)'x');
        for (u32 q = (u32)0; q < (u32)9; q = q + (u32)1)
            {
            w.appendCString(",");
            w.append(parts[q]);
            }
        return w;
        }
    }

    class Lower (Par)
    {

    final void parCheck(void)
        {
        _parGuards = new Map();
        _parRowsK = new Map();
        _parXGrid = new Map();
        _parArrW = new Map();
        _parPairs = new Map();
        _parFns = new Map();
        _parSyms = new Map();
        _parVerdict = new Map();
        _parOnStack = new Map();
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            _parFns.set((Hashable*)f.name(), (Object*)f);
            }
        for (u32 i = (u32)0; i < _m.syms().count(); i = i + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)_m.syms().get(i);
            _parSyms.set((Hashable*)sym.name(), (Object*)sym);
            }
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            if (f.parKernel() != (u8)PARK_BLOCK)
                continue;
            String* cls = f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4);
            // An auto block (--par-style=auto made it from a plain loop) the check
            // would refuse is demoted to a serial run instead, with a warning.
            bool isAuto = parIsAutoBlock(cls.substringBytes((u32)8, cls.byteLength() - (u32)8));
            parReadGridWords(cls.substringBytes((u32)8, cls.byteLength() - (u32)8));
            String* why = (String*)0;
            // A captured class instance, String, Array, Map or block is an owned
            // ivar of the block's class, so its dealloc releases it.
            String* dn = String.withString(cls);
            dn.appendCString("$dealloc");
            IRFunc* dealloc = (IRFunc*)_parFns.get((Hashable*)dn);
            if (dealloc != (IRFunc*)0 && parReleases(dealloc))
                why = String.withCString("captures an ARC'd value (a class instance, String, Array, Map or block); capture plain values, structs and sized arrays");
            if (why == (String*)0)
                {
                String* r = parReason(f);
                if (r.byteLength() > (u32)0)
                    why = r;
                }
            // A block that writes a block-scaled tensor's elements runs
            // serially (a tensor expression's kernel writes whole blocks, one
            // an item). As the reference.
            String* mx = (String*)0;
            Set* mfr = Node.parFresh(cls);
            if (why == (String*)0 && !(mfr != (Set*)0 && mfr.contains((Hashable*)String.withCString("*"))))
                mx = parMxTensorIn(f, new Map());
            if (mx != (String*)0)
                {
                String* what = String.withCString("a block-scaled tensor");
                if (mx.byteLength() > (u32)0)
                    what = String.withFormat("the block-scaled tensor '%s'", mx.cString());
                if (_parSerial == (Set*)0) _parSerial = new Set();
                _parSerial.add((Hashable*)cls);
                if (isAuto)
                    self.warnAtNode(String.withCString("par-auto"),
                                    String.withFormat("this loop runs serially, not as a 'par' block (--par-style): it writes elements of %s, and a write re-rounds a whole block, which two work items could share",
                                                      what.cString()), (Node*)_classDecls.get((Hashable*)cls));
                else
                    self.warnAtNode(String.withCString("par-scatter"),
                                    String.withFormat("this 'par' block runs serially: it writes elements of %s, and a write re-rounds a whole block, which two work items could share; a tensor expression writes whole blocks in parallel",
                                                      what.cString()), (Node*)_classDecls.get((Hashable*)cls));
                continue;
                }
            // A :scan pass: its chunks own disjoint slices (#144).
            if (why == (String*)0 && parIsScanBlock(cls.substringBytes((u32)8, cls.byteLength() - (u32)8)))
                continue;
            // A tensor expression's kernel that no GPU can run runs on the
            // CPU, unannounced. As the reference.
            Set* tfr = Node.parFresh(cls);
            if (why != (String*)0 && tfr != (Set*)0 && tfr.contains((Hashable*)String.withCString("*")))
                {
                // Its CPU threads still cut the work into chunks: a kernel
                // writing f4 elements needs the parity its chunks start on,
                // or two threads could write the halves of one byte (under
                // --foundation-lib, where the FloatPack routines it calls are
                // the library's and keep it off the GPU).
                _parScatter = (String*)0;
                _parGuardList = new Array();
                _parFreshNow = tfr;
                if (parDependence(f, parIvarNames(cls)) == (String*)0 && _parF4Pair >= (i32)0)
                    _parPairs.set((Hashable*)cls, (Object*)Number.with((u32)_parF4Pair));
                _parGuardList = (Array*)0;
                continue;
                }
            if (why == (String*)0)
                {
                // §4: the work items must not touch each other's data.
                _parScatter = (String*)0;
                _parGuardList = new Array();
                _parFreshNow = Node.parFresh(cls);
                _parDepAuto = isAuto;
                String* dep = parDependence(f, parIvarNames(cls));
                _parDepAuto = false;
                if (dep == (String*)0 && _parF4Pair >= (i32)0)
                    _parPairs.set((Hashable*)cls, (Object*)Number.with((u32)_parF4Pair));
                // A loop the compiler lifted by itself is a block only when its
                // items are proved apart: a scatter keeps it serial (a written
                // block's stays a warning). As the reference.
                if (dep == (String*)0 && isAuto && _parScatter != (String*)0)
                    {
                    dep = String.withCString("writes ");
                    dep.append(_parScatter);
                    dep.appendCString(", and two of them could write the same element");
                    }
                // A checked build's loop that checks its subscripts stays a
                // loop: a failed check stops it on the failing iteration,
                // after every one before it, which threads cannot promise,
                // and the plain loop keeps its hoisted and vectorised checks.
                // A written block still runs as written. As the reference.
                if (dep == (String*)0 && isAuto && _boundsCheck && parChecksSubscripts(f))
                    dep = String.withCString("checks its subscripts (a -fbounds-check build), and a failed check must stop the loop on its own iteration");
                if (dep == (String*)0 && _parGuardList.count() > (u32)0)
                    _parGuards.set((Hashable*)cls, (Object*)_parGuardList);
                _parGuardList = (Array*)0;
                // A tensor expression's kernel: independent by construction.
                // As the reference.
                if (_parFreshNow != (Set*)0 && _parFreshNow.contains((Hashable*)String.withCString("*")))
                    continue;
                if (dep == (String*)0)
                    {
                    // A written block's call that may write a buffer from
                    // every item says so the same way (#513). Its code is
                    // unchanged.
                    String* passes = _parScatter == (String*)0 && !isAuto ? parCallScatter(f, parIvarNames(cls)) : (String*)0;
                    if (_parScatter != (String*)0 || passes != (String*)0)
                        {
                        String* w = String.withCString(_parScatter != (String*)0 ? "a 'par' block writes " : "a 'par' block passes ");
                        w.append(_parScatter != (String*)0 ? _parScatter : passes);
                        w.appendCString(", so the compiler cannot prove two work items never write the same element; if they can, the result depends on which runs last");
                        self.warnAtNode(String.withCString("par-scatter"), w, (Node*)_classDecls.get((Hashable*)cls));
                        }
                    // -Wpar-auto says what was wrapped as well as what was demoted.
                    if (isAuto)
                        self.warnAtNode(String.withCString("par-auto"), String.withCString("this loop became a 'par' block (--par-style)"),
                                   (Node*)_classDecls.get((Hashable*)cls));
                    continue;
                    }
                if (isAuto)
                    {
                    if (_parSerial == (Set*)0) _parSerial = new Set();
                    _parSerial.add((Hashable*)cls);
                    String* w2 = String.withCString("this loop runs serially, not as a 'par' block (--par-style): its work items are not independent, since it ");
                    w2.append(dep);
                    self.warnAtNode(String.withCString("par-auto"), w2, (Node*)_classDecls.get((Hashable*)cls));
                    continue;
                    }
                String* m2 = String.withCString("a 'par' block's work items must be independent, but this one ");
                m2.append(dep);
                self.errorAtNode(m2, (Node*)_classDecls.get((Hashable*)cls));
                return;
                }
            if (isAuto)
                {
                if (_parSerial == (Set*)0) _parSerial = new Set();
                _parSerial.add((Hashable*)cls);
                // No par form at all, on the CPU or a GPU: the wording says
                // so. The CPU-only verdict is "runs on the CPU only". As the
                // reference.
                String* w3 = String.withCString("this loop runs serially, not as a 'par' block (--par-style): no par form can run it, on the CPU or a GPU, since it ");
                w3.append(why);
                self.warnAtNode(String.withCString("par-auto"), w3, (Node*)_classDecls.get((Hashable*)cls));
                continue;
                }
            String* msg = String.withCString("a 'par' block must be able to run on a GPU, but this one ");
            msg.append(why);
            self.errorAtNode(msg, (Node*)_classDecls.get((Hashable*)cls));
            return;
            }
        // Every block --par-style=auto's, and every one demoted: the driver
        // builds the unit again without the runtime (#1709). As the reference.
        u32 blocks = (u32)0;
        u32 demoted = (u32)0;
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            if (f.parKernel() != (u8)PARK_BLOCK || !f.name().hasSuffix(String.withCString("$run")))
                continue;
            String* cls = f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4);
            blocks = blocks + (u32)1;
            if (parIsAutoBlock(cls.substringBytes((u32)8, cls.byteLength() - (u32)8))
                && _parSerial != (Set*)0 && _parSerial.contains((Hashable*)cls))
                demoted = demoted + (u32)1;
            }
        _parAllAutoDemoted = blocks > (u32)0 && demoted == blocks;
        self.parResolveKept();
        self.parPureRefs();
        }

    // Each `Par.kept(n)` the parser put at a lifted loop's site becomes the
    // answer: true where block n stays a block, false where par-check demoted
    // it, so the branch not taken is dead code and goes. The call's memory
    // result is its memory input. n is the site's number among the unit's par
    // blocks, which the parser records for each block's class (Node.parSite);
    // the class's name ends in its number among its own file's blocks
    // (#1795), another count once a unit has blocks from more than one file.
    // As the reference.
    final void parResolveKept(void)
        {
        Set* demoted = new Set();
        Array* sv = _parSerial == (Set*)0 ? new Array() : _parSerial.allObjects();
        for (u32 si = (u32)0; si < sv.count(); si = si + (u32)1) {
            u32 site = Node.parSite((String*)sv.get(si));
            if (site > (u32)0)
                demoted.add((Hashable*)Number.with((i64)(site - (u32)1)));
        }
        for (u32 fi = (u32)0; fi < _m.funcs().count(); fi = fi + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(fi);
            for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)f.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* c = (IRInsn*)bb.insns().get(i);
                    if (!c.isOp(opCall) || c.ops().count() != 3)
                        continue;
                    IROperand* callee = (IROperand*)c.ops().get((u32)0);
                    if (callee.kind() != (u8)OPK_SYM || !callee.name().equals(String.withCString("Par$kept")))
                        continue;
                    i64 n = parConstOperand(f, (IROperand*)c.ops().get((u32)1));
                    if (n < (i64)0)
                        continue;
                    // Kept unless site n's block is one par-check made serial.
                    bool keep = !demoted.contains((Hashable*)Number.with(n));
                    IRInsn* k = IRInsn.with(String.withCString("Const"));
                    k.add(IROperand.immI(keep ? (i64)1 : (i64)0, String.withCString("Bool")));
                    k.setRes(c.res());
                    if (c.hasDbg())
                        k.setDbg(c.dbgFile(), c.dbgLine(), c.dbgCol());
                    bb.insns().set(i, (Object*)k);
                    if (c.memRes() != (IRValue*)0)
                        parRewriteUses(f, c.memRes(), (IROperand*)c.ops().get((u32)2));
                    }
                }
            }
        }

    // An integer operand's value: an immediate, or a Const through any
    // width changes. -1 when it is not one.
    final i64 parConstOperand(IRFunc* f, IROperand* o)
        {
        for (u32 depth = (u32)0; depth < (u32)8; depth = depth + (u32)1)
            {
            if (o.kind() == (u8)OPK_IMMI)
                return o.imm();
            if (o.kind() != (u8)OPK_USE)
                return (i64)-1;
            IRInsn* d = parDefOf(f, o.val());
            if (d == (IRInsn*)0 || d.ops().count() != (u32)1)
                return (i64)-1;
            u16 oc = d.opc();
            if (oc != opConst && oc != opZExt
                && oc != opSExt && oc != opTrunc)
                return (i64)-1;
            o = (IROperand*)d.ops().get((u32)0);
            }
        return (i64)-1;
        }

    final IRInsn* parDefOf(IRFunc* f, IRValue* v)
        {
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* d = (IRInsn*)bb.insns().get(i);
                if (d.res() == v)
                    return d;
                }
            }
        return (IRInsn*)0;
        }

    // Every use of `old` in f becomes `to`.
    final void parRewriteUses(IRFunc* f, IRValue* old, IROperand* to)
        {
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                parReplaceUse((IRInsn*)bb.phis().get(i), old, to);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                parReplaceUse((IRInsn*)bb.insns().get(i), old, to);
            if (bb.term() != (IRInsn*)0)
                parReplaceUse(bb.term(), old, to);
            }
        }

    final void parReplaceUse(IRInsn* n, IRValue* old, IROperand* to)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() == old)
                n.ops().set(k, (Object*)to);
            }
        }

    // Whether block <n> (its class ParImpl$<n>) is one --par-style=auto made from a
    // plain loop: its GPU placeholder literal carries `auto;` after the tag.
    // Mirrors the reference's isAutoBlock.
    // The grid's constant width and height for block n, from its placeholder's
    // `gw=`/`gh=` words (0 when absent): set for the dependence test, which
    // runs before the printers' pass reads the words again. As the reference.
    final void parReadGridWords(String* n)
        {
        _mGridW = (i64)0;
        _mGridH = (i64)0;
        _mArrRed = new Map();
        String* plain = String.withCString("__XC_PAR_MSL_");
        plain.append(n);
        plain.appendCString("__");
        String* fastTag = String.withCString("__XC_PAR_FAST_");
        fastTag.append(n);
        fastTag.appendCString("__");
        for (u32 j = (u32)0; j < _m.syms().count(); j = j + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)_m.syms().get(j);
            if (sym.kind() != (u8)SYM_STRINGLIT || sym.bytes() == (Array*)0)
                continue;
            String* tag = (String*)0;
            if (parBytesHavePrefix(sym.bytes(), fastTag)) tag = fastTag;
            else if (parBytesHavePrefix(sym.bytes(), plain)) tag = plain;
            if (tag == (String*)0)
                continue;
            String* key = new String();
            String* val = new String();
            bool inVal = false;
            for (u32 q = tag.byteLength(); q < sym.bytes().count(); q = q + (u32)1)
                {
                u8 c = (u8)((Number*)sym.bytes().get(q)).asU32();
                if (c == (u8)0)
                    break;
                if (c == (u8)';')
                    {
                    if (inVal && key.equals(String.withCString("gw"))) _mGridW = parWordI64(val);
                    if (inVal && key.equals(String.withCString("gh"))) _mGridH = parWordI64(val);
                    // `a<field>=<op>`: an array reduction's field.
                    if (inVal && key.byteLength() > (u32)1 && key.byteAt((u32)0) == (u8)'a')
                        _mArrRed.set((Hashable*)key.substringFromByte((u32)1), (Object*)val);
                    key = new String();
                    val = new String();
                    inVal = false;
                    }
                else if (c == (u8)'=' && !inVal)
                    inVal = true;
                else if (inVal)
                    val.appendByte(c);
                else
                    key.appendByte(c);
                }
            return;
            }
        }
    final bool parIsAutoBlock(String* n)
        {
        String* plain = String.withCString("__XC_PAR_MSL_");
        plain.append(n);
        plain.appendCString("__");
        String* fastTag = String.withCString("__XC_PAR_FAST_");
        fastTag.append(n);
        fastTag.appendCString("__");
        for (u32 j = (u32)0; j < _m.syms().count(); j = j + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)_m.syms().get(j);
            if (sym.kind() != (u8)SYM_STRINGLIT || sym.bytes() == (Array*)0)
                continue;
            String* tag = (String*)0;
            if (parBytesHavePrefix(sym.bytes(), fastTag)) tag = fastTag;
            else if (parBytesHavePrefix(sym.bytes(), plain)) tag = plain;
            if (tag == (String*)0)
                continue;
            String* autoWord = String.withCString("auto;");
            u32 at = tag.byteLength();
            if (sym.bytes().count() < at + autoWord.byteLength())
                return false;
            for (u32 q = (u32)0; q < autoWord.byteLength(); q = q + (u32)1)
                if (((Number*)sym.bytes().get(at + q)).asU32() != (u32)autoWord.byteAt(q))
                    return false;
            return true;
            }
        return false;
        }
    // A pass of a rewritten :scan (#144): its placeholder's words hold
    // `scan;`. Its chunks own disjoint slices of what it writes, so the
    // dependence test does not apply, and it has no GPU form. Mirrors the
    // reference's isScanBlock.
    // Does the function, or one it calls, convert a 16-bit float (a call of
    // FloatPack.xc's _xt_fpk_*)? As the reference's XTParUsesFloatPack.
    // The element index an f4 array element's ElementAddr (the address of its
    // byte) was formed from (f4ElementAddr), or 0 for any other value.
    final IRValue* f4IndexOf(IRValue* ea)
        {
        if (ea == (IRValue*)0)
            return (IRValue*)0;
        for (u32 i = _nibAddrs.count(); i > (u32)0; i = i - (u32)1)
            if ((IRValue*)_nibAddrs.get(i - (u32)1) == ea)
                return (IRValue*)_nibIdx.get(i - (u32)1);
        return (IRValue*)0;
        }

    // The first maths function f calls whose GPU versions differ from the
    // CPU's library (sin, cos, tan, atan), as the source names it, or 0. exp,
    // ln and pow are no longer here: under :goal(accuracy) a GPU runs the
    // deterministic routines (#2107), and the printers say when they cannot.
    // As the reference's XTParTranscendentalIn.
    final String* parTranscendentalIn(IRFunc* f)
        {
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* ci = (IRInsn*)ins.get(i);
                if (!isName(ci.op(), "Call") || ci.ops().count() == 0)
                    continue;
                IROperand* o = (IROperand*)ci.ops().get(0);
                if (o.kind() != (u8)OPK_SYM || o.name() == 0 || !o.name().hasPrefix(String.withCString("Math$")))
                    continue;
                String* m = o.name().substringFromByte((u32)5);
                u32 cut = m.byteLength();
                for (u32 q = (u32)0; q + (u32)1 < m.byteLength(); q = q + (u32)1)
                    if (m.byteAt(q) == (u8)'_' && m.byteAt(q + (u32)1) == (u8)'_')
                        {
                        cut = q;
                        break;
                        }
                m = m.substringBytes((u32)0, cut);
                if (m.equals(String.withCString("sin")) || m.equals(String.withCString("cos")) || m.equals(String.withCString("tan"))
                    || m.equals(String.withCString("atan")))
                    {
                    String* shown = String.withCString("Math.");
                    shown.append(m);
                    return shown;
                    }
                }
            }
        return (String*)0;
        }

    // Does the function write f4 tensor elements (a call of an f4 tensor
    // class's `_set`)? As the reference's XTParWritesF4Tensor.
    final bool parWritesF4Tensor(IRFunc* f)
        {
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* ci = (IRInsn*)ins.get(i);
                if (!isName(ci.op(), "Call") || ci.ops().count() == 0)
                    continue;
                IROperand* o = (IROperand*)ci.ops().get(0);
                if (o.kind() != (u8)OPK_SYM || o.name() == 0)
                    continue;
                if (o.name().hasPrefix(String.withCString("__tensor_f4_")) && o.name().hasSuffix(String.withCString("$_set")))
                    return true;
                }
            }
        return false;
        }

    // Does the function, or one it calls, use a tensor (a call of one of the
    // tensor classes' methods, `__tensor_<T>_<R>$…`)? GPU kernels take no
    // tensor yet, so such a block runs on the CPU. As the reference's
    // XTParTouchesTensor.
    // The module's functions by name (an Array of each name's, in order),
    // built again when the module or its function list changes: the block
    // checks looked a callee up by scanning every function, once per call.
    final Map* parFuncsNamed()
        {
        Array* fs = _m.funcs();
        if (_pfnIdx == (Map*)0 || _pfnIdxMod != _m || _pfnIdxArr != fs || _pfnIdxCount != fs.count())
            {
            _pfnIdx = new Map();
            for (u32 i = (u32)0; i < fs.count(); i = i + (u32)1)
                {
                IRFunc* g = (IRFunc*)fs.get(i);
                if (g.name() == (String*)0)
                    continue;
                Array* same = (Array*)_pfnIdx.get((Hashable*)g.name());
                if (same == (Array*)0)
                    {
                    same = new Array();
                    _pfnIdx.set((Hashable*)g.name(), (Object*)same);
                    }
                same.add((Object*)g);
                }
            _pfnIdxMod = _m;
            _pfnIdxArr = fs;
            _pfnIdxCount = fs.count();
            }
        return _pfnIdx;
        }

    // The block-scaled tensor class (`__tensor_mx_…`) the function, or one
    // it calls, writes elements of (its `_set` or `__putBlock`); "" when only
    // the routines that write (`_xt_mx_write`, `_xt_mx_put`, `_xt_mx_store`)
    // show; 0 for none. As the reference's XTParMxTensorIn (which explains).
    final String* parMxTensorIn(IRFunc* f, Map* seen)
        {
        if (f == 0 || seen.get((Hashable*)f.name()) != 0)
            return (String*)0;
        seen.set((Hashable*)f.name(), (Object*)f.name());
        String* found = (String*)0;
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* ci = (IRInsn*)ins.get(i);
                if (!isName(ci.op(), "Call") || ci.ops().count() == 0)
                    continue;
                IROperand* o = (IROperand*)ci.ops().get(0);
                if (o.kind() != (u8)OPK_SYM || o.name() == 0)
                    continue;
                String* nm = o.name();
                u32 d = nm.byteIndexOf(String.withCString("$"));
                if (nm.hasPrefix(String.withCString("__tensor_mx_")) && d != String.notFound()
                    && (nm.hasSuffix(String.withCString("$_set")) || nm.hasSuffix(String.withCString("$__putBlock"))))
                    return nm.substringBytes((u32)0, d);
                if (isName(nm, "_xt_mx_write") || isName(nm, "_xt_mx_put") || isName(nm, "_xt_mx_store"))
                    found = String.withCString("");
                else if (found == (String*)0)
                    {
                    // The functions of that name, in the module's order.
                    Array* gs = (Array*)parFuncsNamed().get((Hashable*)nm);
                    for (u32 k = 0; gs != (Array*)0 && k < gs.count() && found == (String*)0; k++)
                        found = parMxTensorIn((IRFunc*)gs.get(k), seen);
                    }
                if (found != (String*)0 && found.byteLength() > (u32)0)
                    return found;
                }
            }
        return found;
        }

    final bool parTouchesTensor(IRFunc* f, Map* seen)
        {
        if (f == 0 || seen.get((Hashable*)f.name()) != 0)
            return false;
        seen.set((Hashable*)f.name(), (Object*)f.name());
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* ci = (IRInsn*)ins.get(i);
                if (!isName(ci.op(), "Call") || ci.ops().count() == 0)
                    continue;
                IROperand* o = (IROperand*)ci.ops().get(0);
                if (o.kind() != (u8)OPK_SYM || o.name() == 0)
                    continue;
                if (o.name().hasPrefix(String.withCString("__tensor_")))
                    return true;
                // The functions of that name, in the module's order.
                Array* gs = (Array*)parFuncsNamed().get((Hashable*)o.name());
                for (u32 k = 0; gs != (Array*)0 && k < gs.count(); k++)
                    if (parTouchesTensor((IRFunc*)gs.get(k), seen))
                        return true;
                }
            }
        return false;
        }

    final bool parUsesFloatPack(IRFunc* f, Map* seen)
        {
        if (f == 0 || seen.get((Hashable*)f.name()) != 0)
            return false;
        seen.set((Hashable*)f.name(), (Object*)f.name());
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* ci = (IRInsn*)ins.get(i);
                if (!isName(ci.op(), "Call") || ci.ops().count() == 0)
                    continue;
                IROperand* o = (IROperand*)ci.ops().get(0);
                if (o.kind() != (u8)OPK_SYM || o.name() == 0)
                    continue;
                if (o.name().hasPrefix(String.withCString("_xt_fpk_")))
                    return true;
                // The functions of that name, in the module's order.
                Array* gs = (Array*)parFuncsNamed().get((Hashable*)o.name());
                for (u32 k = 0; gs != (Array*)0 && k < gs.count(); k++)
                    if (parUsesFloatPack((IRFunc*)gs.get(k), seen))
                        return true;
                }
            }
        return false;
        }

    // Does the function, or one it calls, compute in a pack whose values reach
    // below float's normal range: a FloatPack call with 7 or more exponent
    // bits (bf16, f16:pack(e7m8))? Such a block's kernels keep subnormal
    // floats (_mSubn). As the reference's XTParPackKeepsSubnormals.
    final bool parPackKeepsSubnormals(IRFunc* f, Map* seen)
        {
        if (f == 0 || seen.get((Hashable*)f.name()) != 0)
            return false;
        seen.set((Hashable*)f.name(), (Object*)f.name());
        Map* defOf = new Map();
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* di = (IRInsn*)ins.get(i);
                if (di.res() != (IRValue*)0)
                    defOf.set((Hashable*)di.res(), (Object*)di);
                }
            }
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* ci = (IRInsn*)ins.get(i);
                if (!isName(ci.op(), "Call") || ci.ops().count() < 4)
                    continue;
                IROperand* o = (IROperand*)ci.ops().get(0);
                if (o.kind() != (u8)OPK_SYM || o.name() == 0)
                    continue;
                if (o.name().hasPrefix(String.withCString("_xt_fpk_")))
                    {
                    // [callee, value, e, m, ...]: the exponent bits, a constant.
                    IROperand* e = (IROperand*)ci.ops().get(2);
                    i64 v = 0;
                    if (e.kind() == (u8)OPK_IMMI)
                        v = e.imm();
                    else if (e.kind() == (u8)OPK_USE)
                        {
                        IRInsn* d = (IRInsn*)defOf.get((Hashable*)e.val());
                        if (d != (IRInsn*)0 && d.isOp(opConst) && d.ops().count() > 0
                            && ((IROperand*)d.ops().get(0)).kind() == (u8)OPK_IMMI)
                            v = ((IROperand*)d.ops().get(0)).imm();
                        }
                    if (v >= 7)
                        return true;
                    continue;
                    }
                Array* gs = (Array*)parFuncsNamed().get((Hashable*)o.name());
                for (u32 k = 0; gs != (Array*)0 && k < gs.count(); k++)
                    if (parPackKeepsSubnormals((IRFunc*)gs.get(k), seen))
                        return true;
                }
            }
        return false;
        }

    // A pack's spelling from the (e, m) or (e, m, k) a FloatPack call takes,
    // as diagnostics write it. As the reference's XTParPackName.
    final String* parPackName(i64 e, i64 m, i64 k)
        {
        if ((k & 4) != 0)
            return String.withCString("f8:pack(ue8m0)");
        i64 kind = k & 3;
        i64 w = 1 + e + m;
        if (kind == 0 && e == 5 && m == 10)
            return String.withCString("f16");
        if (kind == 0 && e == 8 && m == 7)
            return String.withCString("bf16");
        if (kind == 1 && e == 4 && m == 3)
            return String.withCString("f8");
        if (kind == 2 && e == 2 && m == 1)
            return String.withCString("f4");
        // The kind is written when it is not the split's default: finite
        // for f8's e4m3, ieee for every other.
        i64 def = (w == 8 && e == 4 && m == 3) ? 1 : 0;
        string kn = kind == def ? "" : kind == 0 ? ",ieee" : kind == 1 ? ",finite" : ",none";
        return String.withFormat("f%ld:pack(e%ldm%ld%s)", w, e, m, kn);
        }

    final i64 parPackNum(IROperand* o, Map* defOf)
        {
        if (o.kind() == (u8)OPK_IMMI)
            return o.imm();
        if (o.kind() != (u8)OPK_USE)
            return -1;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
        if (d != (IRInsn*)0 && d.isOp(opConst) && d.ops().count() > 0
            && ((IROperand*)d.ops().get(0)).kind() == (u8)OPK_IMMI)
            return ((IROperand*)d.ops().get(0)).imm();
        return -1;
        }

    // The packs a block computes in, first met first, into names. As the
    // reference's XTParPackNames.
    final void parPackNames(IRFunc* f, Map* seen, Array* names)
        {
        if (f == 0 || seen.get((Hashable*)f.name()) != 0)
            return;
        seen.set((Hashable*)f.name(), (Object*)f.name());
        Map* defOf = new Map();
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* di = (IRInsn*)ins.get(i);
                if (di.res() != (IRValue*)0)
                    defOf.set((Hashable*)di.res(), (Object*)di);
                }
            }
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = 0; i < ins.count(); i++)
                {
                IRInsn* ci = (IRInsn*)ins.get(i);
                if (!isName(ci.op(), "Call") || ci.ops().count() == 0)
                    continue;
                IROperand* o = (IROperand*)ci.ops().get(0);
                if (o.kind() != (u8)OPK_SYM || o.name() == 0)
                    continue;
                String* nm = o.name();
                if (nm.hasPrefix(String.withCString("_xt_fpk_unpack")) || nm.hasPrefix(String.withCString("_xt_fpk_pack_")))
                    {
                    // [callee, value, e, m, (k,) ...]; k for the kinds' routines.
                    bool kinds = nm.hasSuffix(String.withCString("k")) && !nm.equals(String.withCString("_xt_fpk_unpack"));
                    if (ci.ops().count() < (kinds ? (u32)5 : (u32)4))
                        continue;
                    i64 e = parPackNum((IROperand*)ci.ops().get(2), defOf);
                    i64 m = parPackNum((IROperand*)ci.ops().get(3), defOf);
                    i64 k = kinds ? parPackNum((IROperand*)ci.ops().get(4), defOf) : 0;
                    if (e < 0 || m < 0 || k < 0)
                        continue;
                    String* n = parPackName(e, m, k);
                    bool have = false;
                    for (u32 q = 0; q < names.count(); q++)
                        if (((String*)names.get(q)).equals(n))
                            have = true;
                    if (!have)
                        names.add((Object*)n);
                    continue;
                    }
                Array* gs = (Array*)parFuncsNamed().get((Hashable*)nm);
                for (u32 k = 0; gs != (Array*)0 && k < gs.count(); k++)
                    parPackNames((IRFunc*)gs.get(k), seen, names);
                }
            }
        }

    // ` packs=<a>+<b>`, the packs a block's kernels compute in by converting
    // in the kernel, or "". As the reference.
    final String* parPackWords(IRFunc* f)
        {
        Array* names = new Array();
        parPackNames(f, new Map(), names);
        String* w = String.withCString("");
        for (u32 q = 0; q < names.count(); q++)
            {
            w.appendCString(q == 0 ? " packs=" : "+");
            w.append((String*)names.get(q));
            }
        return w;
        }

    final bool parIsScanBlock(String* n)
        {
        String* plain = String.withCString("__XC_PAR_MSL_");
        plain.append(n);
        plain.appendCString("__");
        String* fastTag = String.withCString("__XC_PAR_FAST_");
        fastTag.append(n);
        fastTag.appendCString("__");
        for (u32 j = (u32)0; j < _m.syms().count(); j = j + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)_m.syms().get(j);
            if (sym.kind() != (u8)SYM_STRINGLIT || sym.bytes() == (Array*)0)
                continue;
            String* tag = (String*)0;
            if (parBytesHavePrefix(sym.bytes(), fastTag)) tag = fastTag;
            else if (parBytesHavePrefix(sym.bytes(), plain)) tag = plain;
            if (tag == (String*)0)
                continue;
            String* word = new String();
            for (u32 q = tag.byteLength(); q < sym.bytes().count(); q = q + (u32)1)
                {
                u8 c = (u8)((Number*)sym.bytes().get(q)).asU32();
                if (c == (u8)0)
                    break;
                if (c == (u8)';')
                    {
                    if (word.equals(String.withCString("scan")))
                        return true;
                    word = new String();
                    }
                else
                    word.appendByte(c);
                }
            return false;
            }
        return false;
        }
    static bool parBytesHavePrefix(Array* bytes, String* s)
        {
        if (bytes.count() < s.byteLength())
            return false;
        for (u32 q = (u32)0; q < s.byteLength(); q = q + (u32)1)
            if (((Number*)bytes.get(q)).asU32() != (u32)s.byteAt(q))
                return false;
        return true;
        }

    // The block class's ivars in field order (its parents' first), so field #k
    // of the object is name k-1: field 0 is the object header.
    final Array* parIvarNames(String* cls)
        {
        // The whole ancestry, however deep (a cap of 16 named the wrong ivar
        // in a deeper hierarchy, #281); a class seen twice ends the walk.
        Array* chain = new Array();
        Set* seen = new Set();
        Node* d = (Node*)_classDecls.get((Hashable*)cls);
        while (d != (Node*)0 && !seen.contains((Hashable*)d.name()))
            {
            seen.add((Hashable*)d.name());
            chain.insert((u32)0, (Object*)d);
            String* pn = d.op();
            if (pn == (String*)0 || pn.byteLength() == (u32)0 || pn.equals(d.name()))
                break;
            d = (Node*)_classDecls.get((Hashable*)pn);
            }
        Array* names = new Array();
        for (u32 i = (u32)0; i < chain.count(); i = i + (u32)1)
            {
            Node* c = (Node*)chain.get(i);
            for (u32 j = (u32)0; j < c.kids().count(); j = j + (u32)1)
                {
                Node* v = c.kid(j);
                if (v.kind() == (u16)nkVariableDecl)
                    names.add((Object*)v.name());
                }
            }
        return names;
        }

    // An index as k*i + c in the work item's index i, when it is one.
    final ParIdx* parIndex(IROperand* op, IRValue* iv, Map* def, u32 depth)
        {
        if (depth > (u32)32)
            return ParIdx.of(false, (i64)0, (i64)0);
        if (op.kind() == (u8)OPK_IMMI)
            return ParIdx.of(true, (i64)0, op.imm());
        if (op.kind() != (u8)OPK_USE)
            return ParIdx.of(false, (i64)0, (i64)0);
        if (op.val() != (IRValue*)0 && op.val().seq() == iv.seq())
            return ParIdx.of(true, (i64)1, (i64)0);
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(op.val().seq()));
        if (d == (IRInsn*)0 || d.ops().count() == (u32)0)
            return ParIdx.of(false, (i64)0, (i64)0);
        u16 o = d.opc();
        IROperand* o0 = (IROperand*)d.ops().get((u32)0);
        if (o == opConst)
            {
            if (o0.kind() == (u8)OPK_IMMI)
                return ParIdx.of(true, (i64)0, o0.imm());
            return ParIdx.of(false, (i64)0, (i64)0);
            }
        // A cut to 8 or 16 bits wraps inside the range ((u8)i repeats every
        // 256 items), so the index is not affine in i; a cut to 32 bits is
        // the loop variable's own width (#280).
        if (o == opTrunc && !Lower.parTruncWide(d))
            return ParIdx.of(false, (i64)0, (i64)0);
        if (o == opZExt || o == opSExt || o == opTrunc || o == opCopy)
            return parIndex(o0, iv, def, depth + (u32)1);
        bool isAdd = o == opAdd;
        bool isSub = o == opSub;
        bool isMul = o == opMul;
        if ((!isAdd && !isSub && !isMul) || d.ops().count() < (u32)2)
            return ParIdx.of(false, (i64)0, (i64)0);
        ParIdx* x = parIndex(o0, iv, def, depth + (u32)1);
        ParIdx* y = parIndex((IROperand*)d.ops().get((u32)1), iv, def, depth + (u32)1);
        bool aa = x.affine; i64 ak = x.k; i64 ac = x.c;
        bool ba = y.affine; i64 bk = y.k; i64 bc = y.c;
        if (!aa || !ba)
            return ParIdx.of(false, (i64)0, (i64)0);
        if (isAdd)
            return ParIdx.of(true, ak + bk, ac + bc);
        if (isSub)
            return ParIdx.of(true, ak - bk, ac - bc);
        // The products must not overflow (#280).
        if (ak == (i64)0 && Lower.parMulOk(ac, bk) && Lower.parMulOk(ac, bc))
            return ParIdx.of(true, ac * bk, ac * bc);
        if (bk == (i64)0 && Lower.parMulOk(bc, ak) && Lower.parMulOk(bc, ac))
            return ParIdx.of(true, bc * ak, bc * ac);
        return ParIdx.of(false, (i64)0, (i64)0);
        }

    // A Trunc to 32 bits or more (#280).
    static bool parTruncWide(IRInsn* d)
        {
        if (d.res() == (IRValue*)0 || d.res().ty() == (String*)0)
            return false;
        String* t = d.res().ty();
        return IRType.is(t, tyI32) || IRType.is(t, tyU32)
            || IRType.is(t, tyI64) || IRType.is(t, tyU64);
        }
    // a * b fits comfortably in an i64: both under 2^31 in magnitude.
    static bool parMulOk(i64 a, i64 b)
        {
        i64 lim = (i64)2147483647;
        return a == (i64)0 || b == (i64)0 || (a <= lim && a >= (i64)0 - lim && b <= lim && b >= (i64)0 - lim);
        }

    // An index with one symbolic term besides i: k*i + c + m*v, where v is a
    // captured integer of the block (a field of its object). As the reference.
    final ParIdx* parSymIndex(IROperand* op, IRValue* iv, IRValue* selfVal, Map* def, u32 depth)
        {
        ParIdx* no = ParIdx.of(false, (i64)0, (i64)0);
        if (depth > (u32)32)
            return no;
        if (op.kind() == (u8)OPK_IMMI)
            return ParIdx.of(true, (i64)0, op.imm());
        if (op.kind() != (u8)OPK_USE)
            return no;
        if (op.val() != (IRValue*)0 && op.val().seq() == iv.seq())
            return ParIdx.of(true, (i64)1, (i64)0);
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(op.val().seq()));
        if (d == (IRInsn*)0 || d.ops().count() == (u32)0)
            return no;
        u16 o = d.opc();
        IROperand* o0 = (IROperand*)d.ops().get((u32)0);
        if (o == opConst)
            return o0.kind() == (u8)OPK_IMMI ? ParIdx.of(true, (i64)0, o0.imm()) : no;
        if (o == opTrunc && !Lower.parTruncWide(d))
            return no;
        if (o == opZExt || o == opSExt || o == opTrunc || o == opCopy)
            return parSymIndex(o0, iv, selfVal, def, depth + (u32)1);
        if (o == opLoad)
            {
            if (o0.kind() != (u8)OPK_USE || d.res() == (IRValue*)0 || !Lower.parIntType(d.res().ty()))
                return no;
            IRInsn* fa = (IRInsn*)def.get((Hashable*)String.withU32(o0.val().seq()));
            if (fa == (IRInsn*)0 || !fa.isOp(opFieldAddr) || fa.ops().count() < 2)
                return no;
            IROperand* f0 = (IROperand*)fa.ops().get((u32)0);
            IROperand* f1 = (IROperand*)fa.ops().get((u32)1);
            if (f0.kind() != (u8)OPK_USE || f0.val() == (IRValue*)0 || selfVal == (IRValue*)0 || f0.val().seq() != selfVal.seq()
                || f1.kind() != (u8)OPK_IMMI || f1.imm() < (i64)3)
                return no;
            return ParIdx.sym(true, (i64)0, (i64)0, f1.imm(), (i64)1);
            }
        bool isAdd = o == opAdd;
        bool isSub = o == opSub;
        bool isMul = o == opMul;
        if ((!isAdd && !isSub && !isMul) || d.ops().count() < (u32)2)
            return no;
        ParIdx* a = parSymIndex(o0, iv, selfVal, def, depth + (u32)1);
        ParIdx* b = parSymIndex((IROperand*)d.ops().get((u32)1), iv, selfVal, def, depth + (u32)1);
        if (!a.affine || !b.affine)
            return no;
        if (isMul)
            {
            // Only by a constant: k*i times v is not a form.
            bool aConst = a.k == (i64)0 && a.slot < (i64)0;
            bool bConst = b.k == (i64)0 && b.slot < (i64)0;
            if (!aConst && !bConst)
                return no;
            ParIdx* s = aConst ? b : a;
            i64 fct = aConst ? a.c : b.c;
            if (!Lower.parMulOk(s.k, fct) || !Lower.parMulOk(s.c, fct) || !Lower.parMulOk(s.m, fct) || !Lower.parMulOk(s.m2, fct))
                return no;
            ParIdx* r = ParIdx.sym(true, s.k * fct, s.c * fct, s.slot, s.m * fct);
            r.slot2 = s.slot2;
            r.m2 = s.m2 * fct;
            return r;
            }
        // The terms of both sides, merged by field: two at most, as the
        // reference.
        i64 sign = isSub ? (i64)-1 : (i64)1;
        i64 tsl[4];
        i64 tm[4];
        tsl[0] = a.slot; tm[0] = a.slot >= (i64)0 ? a.m : (i64)0;
        tsl[1] = a.slot2; tm[1] = a.m2;
        tsl[2] = b.slot; tm[2] = sign * (b.slot >= (i64)0 ? b.m : (i64)0);
        tsl[3] = b.slot2; tm[3] = sign * b.m2;
        i64 sl[4];
        i64 mm[4];
        u32 n = (u32)0;
        for (u32 t = (u32)0; t < (u32)4; t = t + (u32)1)
            {
            if (tm[t] == (i64)0)
                continue;
            u32 at = n;
            for (u32 q = (u32)0; q < n; q = q + (u32)1)
                if (sl[q] == tsl[t])
                    at = q;
            if (at == n)
                {
                sl[n] = tsl[t];
                mm[n] = (i64)0;
                n = n + (u32)1;
                }
            mm[at] = mm[at] + tm[t];
            }
        u32 kept = (u32)0;
        for (u32 q = (u32)0; q < n; q = q + (u32)1)
            if (mm[q] != (i64)0)
                {
                sl[kept] = sl[q];
                mm[kept] = mm[q];
                kept = kept + (u32)1;
                }
        if (kept > (u32)2)
            return no;
        if (kept == (u32)2 && sl[1] < sl[0])
            {
            i64 ts = sl[0]; sl[0] = sl[1]; sl[1] = ts;
            i64 tv = mm[0]; mm[0] = mm[1]; mm[1] = tv;
            }
        ParIdx* r = ParIdx.sym(true, a.k + sign * b.k, a.c + sign * b.c, kept > (u32)0 ? sl[0] : (i64)-1,
                               kept > (u32)0 ? mm[0] : (i64)0);
        r.slot2 = kept > (u32)1 ? sl[1] : (i64)0;
        r.m2 = kept > (u32)1 ? mm[1] : (i64)0;
        return r;
        }
    static bool parIntType(String* t)
        {
        if (t == (String*)0)
            return false;
        return IRType.is(t, tyI8) || IRType.is(t, tyU8) || IRType.is(t, tyI16)
            || IRType.is(t, tyU16) || IRType.is(t, tyI32) || IRType.is(t, tyU32)
            || IRType.is(t, tyI64) || IRType.is(t, tyU64);
        }
    // Whether a read at r and a write at w (symbolic forms) can be settled by
    // the run, and the guard "slot:m:d0:k" if so (as the reference's
    // parGuardFor), else 0.
    static String* parGuardFor(ParIdx* r, ParIdx* w)
        {
        if (!r.affine || !w.affine || r.k != w.k || r.k == (i64)0 || r.m2 != (i64)0 || w.m2 != (i64)0)
            return (String*)0;
        if (r.slot >= (i64)0 && w.slot >= (i64)0 && r.slot != w.slot)
            return (String*)0;
        i64 sl = w.slot >= (i64)0 ? w.slot : r.slot;
        i64 mm = (w.slot >= (i64)0 ? w.m : (i64)0) - (r.slot >= (i64)0 ? r.m : (i64)0);
        if (sl < (i64)0 || mm == (i64)0)
            return (String*)0;
        String* g = String.withI64(sl);
        g.appendCString(":"); g.append(String.withI64(mm));
        g.appendCString(":"); g.append(String.withI64(w.c - r.c));
        g.appendCString(":"); g.append(String.withI64(r.k));
        return g;
        }

    // The general form where parGuardFor cannot settle a pair (unequal
    // strides, or a captured integer on each side): the run checks the
    // written and the read elements are disjoint ranges, or, with one stride,
    // the parGuardFor test. "x:<kw>:<cw>:<slotw>:<mw>:<kr>:<cr>:<slotr>:<mr>",
    // slot -1 (m 0) for a side with none. As the reference's
    // parIntervalGuardFor.
    static String* parIntervalGuardFor(ParIdx* r, ParIdx* w)
        {
        if (!r.affine || !w.affine || (r.k == (i64)0 && w.k == (i64)0))
            return (String*)0;
        if (r.k == w.k && r.slot < (i64)0 && w.slot < (i64)0)
            return (String*)0;
        if (r.k == w.k && ParIdx.sameTerms(r, w))
            return (String*)0;
        String* g = String.withCString("x:");
        g.append(String.withI64(w.k)); g.appendCString(":");
        g.append(String.withI64(w.c)); g.appendCString(":");
        g.append(String.withI64(w.slot >= (i64)0 ? w.slot : (i64)-1)); g.appendCString(":");
        g.append(String.withI64(w.slot >= (i64)0 ? w.m : (i64)0)); g.appendCString(":");
        g.append(String.withI64(r.k)); g.appendCString(":");
        g.append(String.withI64(r.c)); g.appendCString(":");
        g.append(String.withI64(r.slot >= (i64)0 ? r.slot : (i64)-1)); g.appendCString(":");
        g.append(String.withI64(r.slot >= (i64)0 ? r.m : (i64)0));
        // A second captured integer on either side, after both.
        if (r.m2 != (i64)0 || w.m2 != (i64)0)
            {
            g.appendCString(":"); g.append(String.withI64(w.m2 != (i64)0 ? w.slot2 : (i64)-1));
            g.appendCString(":"); g.append(String.withI64(w.m2));
            g.appendCString(":"); g.append(String.withI64(r.m2 != (i64)0 ? r.slot2 : (i64)-1));
            g.appendCString(":"); g.append(String.withI64(r.m2));
            }
        return g;
        }

    // The GCD test, on the "1 k c" / "0 0 0" forms the dependence check
    // keeps (mirrors parDependent in the reference): a read at r and a write
    // at w can meet across two work items unless they are the same element
    // of the same item, or k1*i1 + c1 == k2*i2 + c2 has no integer solution,
    // which is when gcd(k1, k2) does not divide c2 - c1. A form that is not
    // affine in i is taken as able to meet anything.
    static i64 parFormNum(String* s, u32 field)
        {
        u32 at = (u32)0;
        for (u32 f = (u32)0; f < field; f = f + (u32)1)
            {
            while (at < s.byteLength() && s.byteAt(at) != (u8)' ')
                at = at + (u32)1;
            at = at + (u32)1;
            }
        bool neg = at < s.byteLength() && s.byteAt(at) == (u8)'-';
        if (neg)
            at = at + (u32)1;
        i64 v = (i64)0;
        while (at < s.byteLength() && s.byteAt(at) >= (u8)'0' && s.byteAt(at) <= (u8)'9')
            {
            v = v * (i64)10 + (i64)(s.byteAt(at) - (u8)'0');
            at = at + (u32)1;
            }
        return neg ? (i64)0 - v : v;
        }
    static i64 parGcd(i64 a, i64 b)
        {
        if (a < (i64)0) a = (i64)0 - a;
        if (b < (i64)0) b = (i64)0 - b;
        while (b != (i64)0)
            {
            i64 t = a % b;
            a = b;
            b = t;
            }
        return a;
        }
    static bool parFormDep(String* r, String* w)
        {
        if (!r.hasPrefix(String.withCString("1 ")) || !w.hasPrefix(String.withCString("1 ")))
            return true;
        return Lower.parAffineDep(Lower.parFormNum(r, (u32)1), Lower.parFormNum(r, (u32)2),
                                  Lower.parFormNum(w, (u32)1), Lower.parFormNum(w, (u32)2));
        }
    static bool parAffineDep(i64 rk, i64 rc, i64 wk, i64 wc)
        {
        if (rk == wk && rc == wc)
            return false;
        i64 g = Lower.parGcd(rk, wk);
        i64 d = wc - rc;
        if (g == (i64)0)
            return false;
        return d % g == (i64)0;
        }

    final String* parShownIndex(bool affine, i64 k, i64 c)
        {
        if (!affine)
            return String.withCString(" at an index computed from data");
        String* s = String.withCString("[");
        if (k == (i64)1)
            s.appendCString("i");
        else if (k != (i64)0)
            {
            s.append(String.withI64(k));
            s.appendCString("*i");
            }
        if (k == (i64)0)
            s.append(String.withI64(c));
        else if (c > (i64)0)
            {
            s.appendCString(" + ");
            s.append(String.withI64(c));
            }
        else if (c < (i64)0)
            {
            s.appendCString(" - ");
            s.append(String.withI64((i64)0 - c));
            }
        s.appendCString("]");
        return s;
        }

    // The buffer an address indexes into, by name, or 0 when it is not one: a
    // captured array is a pointer ivar of the block's object, a global array
    // its symbol.
    // A tensor accessor's element type, from its symbol
    // `__tensor_<T>_<R>$_get`: `<T>` (the rank and method cut off). As the
    // reference's XTTensorElemOf.
    static String* tensorElemOf(String* sym)
        {
        u32 d = sym.indexOfByte((u8)'$');
        String* cls = sym;
        if (d != String.notFound())
            cls = sym.substringBytes((u32)0, d);
        u32 us = cls.lastIndexOfByte((u8)'_');
        if (us == String.notFound() || us < (u32)9)
            return cls;
        return cls.substringBytes((u32)9, us - (u32)9);
        }

    // The captured tensor whose address `base` is (the block object's field
    // k, or a pointer loaded from it): its name, or 0. As the reference's
    // tensorOf.
    final String* parTensorOf(IROperand* base, Array* ivars, Map* def)
        {
        if (base.kind() != (u8)OPK_USE)
            return (String*)0;
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(base.val().seq()));
        if (d != (IRInsn*)0 && d.isOp(opLoad) && d.ops().count() > (u32)0
            && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            d = (IRInsn*)def.get((Hashable*)String.withU32(((IROperand*)d.ops().get((u32)0)).val().seq()));
        if (d == (IRInsn*)0 || !d.isOp(opFieldAddr) || d.ops().count() < 2)
            return (String*)0;
        IROperand* f0 = (IROperand*)d.ops().get((u32)0);
        IROperand* f1 = (IROperand*)d.ops().get((u32)1);
        if (f0.kind() != (u8)OPK_USE || f0.val() == (IRValue*)0 || def.get((Hashable*)String.withU32(f0.val().seq())) != (Object*)0 || f1.kind() != (u8)OPK_IMMI)
            return (String*)0;
        i64 k = f1.imm();
        if (k < (i64)1 || k > (i64)ivars.count())
            return (String*)0;
        return (String*)ivars.get((u32)(k - (i64)1));
        }

    // Tensor elements in a block: `t[i, j]` is a call of the tensor class's
    // _get or _set, the tensor's address first and its first index next. Two
    // tensor values may share one storage, so a block writes through one
    // tensor only, and each work item keeps to its own first index: every
    // write's, and every read's of the written tensor, is the one k * i + c
    // with k != 0. So is every read of another tensor of the same element
    // type, which may share the written one's storage, unless both are fresh
    // locals (Node.parFresh). The dependence, or 0. As the reference's
    // tensorDependenceIn.
    final String* parTensorDependence(IRFunc* f, IRValue* iv, Array* ivars, Map* def)
        {
        String* wbuf = (String*)0;
        String* wsym = (String*)0;
        i64 wk = 0;
        i64 wc = 0;
        // A second written tensor: a slice of the same tensor as the first,
        // split at the same place (`a&b` in Node.parFresh, the parser's
        // parTensorDisjoint).
        String* wbuf2 = (String*)0;
        i64 wk2 = 0;
        i64 wc2 = 0;
        for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
            for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)f.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* ip = (IRInsn*)bb.insns().get(i);
                    if (!isName(ip.op(), "Call") || ip.ops().count() < (u32)3)
                        continue;
                    IROperand* o = (IROperand*)ip.ops().get((u32)0);
                    if (o.kind() != (u8)OPK_SYM || o.name() == 0 || !o.name().hasPrefix(String.withCString("__tensor_")))
                        continue;
                    if (!o.name().hasSuffix(String.withCString(pass == (u32)0 ? "$_set" : "$_get")))
                        continue;
                    String* buf = parTensorOf((IROperand*)ip.ops().get((u32)1), ivars, def);
                    ParIdx* x = parIndex((IROperand*)ip.ops().get((u32)2), iv, def, (u32)0);
                    if (pass == (u32)0)
                        {
                        if (buf == (String*)0)
                            return String.withCString("writes a tensor it cannot name, which may share a storage with another, so two work items could write one element");
                        if (wbuf != (String*)0 && !buf.equals(wbuf))
                            {
                            bool second = false;
                            if (wbuf2 != (String*)0)
                                second = buf.equals(wbuf2);
                            else
                                second = self.parFreshHas(wbuf, "&", buf);
                            if (!second)
                                return String.withFormat("writes the tensors '%s' and '%s', which may share one storage, so two work items could write one element; write one tensor in a block",
                                                         self.parShown(wbuf).cString(), self.parShown(buf).cString());
                            if (!x.affine || x.k == (i64)0)
                                return String.withFormat("writes the tensor '%s' at a first index that is not k * i + c, so two work items could write one element",
                                                         self.parShown(buf).cString());
                            if (wbuf2 != (String*)0 && (x.k != wk2 || x.c != wc2))
                                return String.withFormat("writes the tensor '%s' at two first indices, so two work items could write one element",
                                                         self.parShown(buf).cString());
                            wbuf2 = buf;
                            wk2 = x.k;
                            wc2 = x.c;
                            continue;
                            }
                        if (!x.affine || x.k == (i64)0)
                            return String.withFormat("writes the tensor '%s' at a first index that is not k * i + c, so two work items could write one element",
                                                     self.parShown(buf).cString());
                        if (wbuf != (String*)0 && (x.k != wk || x.c != wc))
                            return String.withFormat("writes the tensor '%s' at two first indices, so two work items could write one element",
                                                     self.parShown(buf).cString());
                        wbuf = buf;
                        wk = x.k;
                        wc = x.c;
                        wsym = Lower.tensorElemOf(o.name());
                        continue;
                        }
                    if (wbuf == (String*)0)
                        continue;
                    bool at1 = x.affine && x.k == wk && x.c == wc;
                    bool at2 = wbuf2 != (String*)0 && x.affine && x.k == wk2 && x.c == wc2;
                    if (buf != (String*)0 && (buf.equals(wbuf) || (wbuf2 != (String*)0 && buf.equals(wbuf2))))
                        {
                        bool first = buf.equals(wbuf);
                        if ((first && !at1) || (!first && !at2))
                            return String.withFormat("reads the tensor '%s' at a first index other than the one it writes, so a work item could read an element another one writes",
                                                     self.parShown(buf).cString());
                        continue;
                        }
                    // A read of another tensor elsewhere than a written row:
                    // of any tensor that may share a written one's storage
                    // (the same element type, unless the two are distinct).
                    // As the reference.
                    if (!Lower.tensorElemOf(o.name()).equals(wsym))
                        continue;
                    for (u32 w = (u32)0; w < (u32)2; w = w + (u32)1)
                        {
                        String* wb = w == (u32)0 ? wbuf : wbuf2;
                        bool at = w == (u32)0 ? at1 : at2;
                        if (wb == (String*)0 || at || self.parTensorsDistinct(buf, wb))
                            continue;
                        String* bs = String.withCString("?");
                        if (buf != (String*)0)
                            bs = self.parShown(buf);
                        return String.withFormat("writes the tensor '%s' and reads the tensor '%s' at a different row; they may share storage: read '%s' at the same row, or copy it first",
                                                 self.parShown(wb).cString(), bs.cString(), bs.cString());
                        }
                    }
                }
        return (String*)0;
        }

    // Is "<x><sep><y>" in the block's tensor set (Node.parFresh)?
    final bool parFreshHas(String* x, string sep, String* y)
        {
        if (_parFreshNow == (Set*)0 || x == (String*)0 || y == (String*)0)
            return false;
        String* k = String.withString(x);
        k.appendCString(sep);
        k.append(y);
        return _parFreshNow.contains((Hashable*)k);
        }

    // Two tensors that cannot share a storage: both fresh locals, or views of
    // two fresh locals (`a|b`). As the reference's distinct.
    final bool parTensorsDistinct(String* x, String* y)
        {
        if (x == (String*)0 || y == (String*)0 || _parFreshNow == (Set*)0)
            return false;
        if (_parFreshNow.contains((Hashable*)x) && _parFreshNow.contains((Hashable*)y))
            return true;
        return self.parFreshHas(x, "|", y);
        }

    // The buffer an element access's base names for the dependence check
    // (#1510): what parBufferOf names, and also a pointer loaded from a data
    // global (`u8* gDeg`), or from a field of an object whose pointer this
    // names in turn, through pointer casts. Reads and writes through such a
    // pointer are then checked like a global array's. Footprints and
    // placement keep parBufferOf. As the reference.
    final String* parDepBufferOf(IROperand* base, IRValue* selfVal, Array* ivars, Map* def, u32 depth)
        {
        String* buf = parBufferOf(base, selfVal, ivars, def);
        if (buf != (String*)0 || depth > (u32)4 || base.kind() != (u8)OPK_USE || base.val() == (IRValue*)0)
            return buf;
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(base.val().seq()));
        while (d != (IRInsn*)0 && d.isOp(opBitcast) && d.ops().count() == (u32)1
               && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            d = (IRInsn*)def.get((Hashable*)String.withU32(((IROperand*)d.ops().get((u32)0)).val().seq()));
        if (d == (IRInsn*)0 || !d.isOp(opLoad) || d.ops().count() == (u32)0)
            return (String*)0;
        IROperand* l0 = (IROperand*)d.ops().get((u32)0);
        if (l0.kind() != (u8)OPK_USE || l0.val() == (IRValue*)0)
            return (String*)0;
        IRInsn* a = (IRInsn*)def.get((Hashable*)String.withU32(l0.val().seq()));
        if (a == (IRInsn*)0 || a.ops().count() == (u32)0)
            return (String*)0;
        IROperand* a0 = (IROperand*)a.ops().get((u32)0);
        if (a.isOp(opAddrOf) && a0.kind() == (u8)OPK_SYM)
            {
            IRSymbol* s = (IRSymbol*)_parSyms.get((Hashable*)a0.name());
            if (s != (IRSymbol*)0 && s.kind() == (u8)SYM_DATAGLOBAL)
                return a0.name();
            return (String*)0;
            }
        if (!a.isOp(opFieldAddr) || a.ops().count() < (u32)2)
            return (String*)0;
        IROperand* a1 = (IROperand*)a.ops().get((u32)1);
        if (a1.kind() != (u8)OPK_IMMI)
            return (String*)0;
        String* obj = parDepBufferOf(a0, selfVal, ivars, def, depth + (u32)1);
        if (obj == (String*)0)
            return (String*)0;
        // Named for the message as the field's place: field 1 is the first
        // field the class declares (field 0 is the object's header).
        String* key = String.withString(obj);
        key.appendCString("'s field ");
        key.append(String.withI64(a1.imm()));
        return key;
        }

    final String* parBufferOf(IROperand* base, IRValue* selfVal, Array* ivars, Map* def)
        {
        if (base.kind() != (u8)OPK_USE)
            return (String*)0;
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(base.val().seq()));
        // Through a pointer cast (the C path casts its untyped pointers
        // where they are used).
        while (d != (IRInsn*)0 && d.isOp(opBitcast) && d.ops().count() == 1
               && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            d = (IRInsn*)def.get((Hashable*)String.withU32(((IROperand*)d.ops().get((u32)0)).val().seq()));
        if (d == (IRInsn*)0 || d.ops().count() == (u32)0)
            return (String*)0;
        IROperand* o0 = (IROperand*)d.ops().get((u32)0);
        if (d.isOp(opAddrOf) && o0.kind() == OPK_SYM)
            {
            IRSymbol* s = (IRSymbol*)_parSyms.get((Hashable*)o0.name());
            if (s != (IRSymbol*)0 && s.kind() == (u8)SYM_DATAGLOBAL)
                return o0.name();
            return (String*)0;
            }
        if (!d.isOp(opLoad) || o0.kind() != OPK_USE)
            return (String*)0;
        IRInsn* fa = (IRInsn*)def.get((Hashable*)String.withU32(o0.val().seq()));
        if (fa == (IRInsn*)0 || !fa.isOp(opFieldAddr) || fa.ops().count() < 2)
            return (String*)0;
        IROperand* f0 = (IROperand*)fa.ops().get((u32)0);
        IROperand* f1 = (IROperand*)fa.ops().get((u32)1);
        // `self`: the body refers to its first parameter through a value it
        // does not define (the parameters are made again for the body, so
        // params()[0] is not the same object).
        if (f0.kind() != (u8)OPK_USE || f0.val() == (IRValue*)0 || def.get((Hashable*)String.withU32(f0.val().seq())) != (Object*)0 || f1.kind() != (u8)OPK_IMMI)
            return (String*)0;
        i64 k = f1.imm();
        if (k < (i64)1 || k > (i64)ivars.count())
            return (String*)0;
        return (String*)ivars.get((u32)(k - (i64)1));
        }

    // A monomial's atoms in byte order: the product's name. As the
    // reference's sorted '.'-joined atoms (the atoms are one letter each).
    final String* parMono(String* a, String* b)
        {
        String* all = String.withString(a);
        all.append(b);
        String* out = String.withCString("");
        u32 n = all.byteLength();
        Array* used = new Array();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            used.add((Object*)Number.with((u32)0));
        for (u32 r = (u32)0; r < n; r = r + (u32)1)
            {
            u32 best = n;
            for (u32 i = (u32)0; i < n; i = i + (u32)1)
                {
                if (((Number*)used.get(i)).asU32() != (u32)0)
                    continue;
                if (best == n || all.byteAt(i) < all.byteAt(best))
                    best = i;
                }
            used.set(best, (Object*)Number.with((u32)1));
            out.appendByte(all.byteAt(best));
            }
        return out;
        }

    // The decimal value of a placeholder word (`gw=640`).
    static i64 parWordI64(String* s)
        {
        i64 v = (i64)0;
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            if (s.byteAt(i) >= (u8)'0' && s.byteAt(i) <= (u8)'9')
                v = v * (i64)10 + (i64)(s.byteAt(i) - (u8)'0');
        return v;
        }

    final i64 parCoef(Map* p, String* m)
        {
        Number* v = (Number*)p.get((Hashable*)m);
        return v == (Number*)0 ? (i64)0 : v.asI64();
        }

    final Map* parPoly1(string m, i64 c)
        {
        Map* p = new Map();
        p.set((Hashable*)String.withCString(m), (Object*)Number.with(c));
        return p;
        }

    final bool parIsAtom(Map* p, string a)
        {
        return p.count() == (u32)1 && parCoef(p, String.withCString(a)) == (i64)1;
        }

    // A `par :grid` block's index as a polynomial over its point and size:
    // atoms i (the flat index), W and H (the par$w and par$h ivars), x (i % W),
    // q (i / W), y ((i / W) % H) and z (i / (W*H)); "" is the constant. 0 when
    // the index is anything else. A captured integer (another field of the
    // block's object, as parSymIndex takes it) is the atom "#<field>", only ever
    // times a constant. As the reference's gridPoly.
    final Map* parGridPoly(IROperand* op, IRValue* iv, IRValue* selfVal, Array* ivars, Map* def, u32 depth)
        {
        if (depth > (u32)32)
            return (Map*)0;
        if (op.kind() == (u8)OPK_IMMI)
            return parPoly1("", op.imm());
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            return (Map*)0;
        if (op.val().seq() == iv.seq())
            return parPoly1("i", (i64)1);
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(op.val().seq()));
        if (d == (IRInsn*)0 || d.ops().count() == (u32)0)
            return (Map*)0;
        u16 o = d.opc();
        IROperand* o0 = (IROperand*)d.ops().get((u32)0);
        if (o == opConst)
            return o0.kind() == (u8)OPK_IMMI ? parPoly1("", o0.imm()) : (Map*)0;
        if (o == opTrunc && !Lower.parTruncWide(d))
            return (Map*)0;
        if (o == opZExt || o == opSExt || o == opTrunc || o == opCopy)
            return parGridPoly(o0, iv, selfVal, ivars, def, depth + (u32)1);
        if (o == opLoad)
            {
            // An ivar of the block's object: the grid's width or height.
            String* n = parBufferOf(op, (IRValue*)0, ivars, def);
            if (n != (String*)0 && n.equals(String.withCString("par$w")))
                return parPoly1("W", (i64)1);
            if (n != (String*)0 && n.equals(String.withCString("par$h")))
                return parPoly1("H", (i64)1);
            // A captured integer: the same test as parSymIndex's.
            if (o0.kind() != (u8)OPK_USE || o0.val() == (IRValue*)0 || d.res() == (IRValue*)0 || !Lower.parIntType(d.res().ty()))
                return (Map*)0;
            IRInsn* fa = (IRInsn*)def.get((Hashable*)String.withU32(o0.val().seq()));
            if (fa == (IRInsn*)0 || !fa.isOp(opFieldAddr) || fa.ops().count() < 2)
                return (Map*)0;
            IROperand* f0 = (IROperand*)fa.ops().get((u32)0);
            IROperand* f1 = (IROperand*)fa.ops().get((u32)1);
            if (f0.kind() != (u8)OPK_USE || f0.val() == (IRValue*)0 || selfVal == (IRValue*)0 || f0.val().seq() != selfVal.seq()
                || f1.kind() != (u8)OPK_IMMI || f1.imm() < (i64)3)
                return (Map*)0;
            Map* cp = new Map();
            String* cm = String.withCString("#");
            cm.append(String.withI64(f1.imm()));
            cp.set((Hashable*)cm, (Object*)Number.with((i64)1));
            return cp;
            }
        if (d.ops().count() < (u32)2)
            return (Map*)0;
        bool isRem = o == opURem;
        bool isDiv = o == opUDiv;
        bool isAdd = o == opAdd;
        bool isSub = o == opSub;
        bool isMul = o == opMul;
        if (!isRem && !isDiv && !isAdd && !isSub && !isMul)
            return (Map*)0;
        Map* a = parGridPoly(o0, iv, selfVal, ivars, def, depth + (u32)1);
        Map* b = parGridPoly((IROperand*)d.ops().get((u32)1), iv, selfVal, ivars, def, depth + (u32)1);
        if (a == (Map*)0 || b == (Map*)0)
            return (Map*)0;
        if (isRem && parIsAtom(a, "i") && parIsAtom(b, "W"))
            return parPoly1("x", (i64)1);
        if (isRem && parIsAtom(a, "q") && parIsAtom(b, "H"))
            return parPoly1("y", (i64)1);
        if (isDiv && parIsAtom(a, "i") && parIsAtom(b, "W"))
            return parPoly1("q", (i64)1);
        if (isDiv && parIsAtom(a, "i") && parIsAtom(b, "HW"))
            return parPoly1("z", (i64)1);
        if (isRem || isDiv)
            return (Map*)0;
        Map* r = new Map();
        Array* ak = a.allKeys();
        Array* bk = b.allKeys();
        if (isMul)
            {
            // A captured integer only times a constant.
            if ((parHasCap(a) && !parIsConst(b)) || (parHasCap(b) && !parIsConst(a)))
                return (Map*)0;
            for (u32 i = (u32)0; i < ak.count(); i = i + (u32)1)
                for (u32 j = (u32)0; j < bk.count(); j = j + (u32)1)
                    {
                    String* ma = (String*)ak.get(i);
                    String* mb = (String*)bk.get(j);
                    if (!Lower.parMulOk(parCoef(a, ma), parCoef(b, mb)))
                        return (Map*)0;
                    String* m = parMono(ma, mb);
                    r.set((Hashable*)m, (Object*)Number.with(parCoef(r, m) + parCoef(a, ma) * parCoef(b, mb)));
                    }
            }
        else
            {
            for (u32 i = (u32)0; i < ak.count(); i = i + (u32)1)
                {
                String* m = (String*)ak.get(i);
                r.set((Hashable*)m, (Object*)Number.with(parCoef(a, m)));
                }
            i64 sign = isSub ? (i64)-1 : (i64)1;
            for (u32 j = (u32)0; j < bk.count(); j = j + (u32)1)
                {
                String* m = (String*)bk.get(j);
                r.set((Hashable*)m, (Object*)Number.with(parCoef(r, m) + sign * parCoef(b, m)));
                }
            }
        Array* rk = r.allKeys();
        for (u32 i = (u32)0; i < rk.count(); i = i + (u32)1)
            {
            String* m = (String*)rk.get(i);
            if (m.byteLength() > (u32)0 && parCoef(r, m) == (i64)0)
                r.remove((Hashable*)m);
            }
        return r;
        }

    final bool parHasCap(Map* p)
        {
        Array* ks = p.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            if (((String*)ks.get(i)).hasPrefix(String.withCString("#")))
                return true;
        return false;
        }

    final bool parIsConst(Map* p)
        {
        return p.count() == (u32)0 || (p.count() == (u32)1 && p.get((Hashable*)String.withCString("")) != (Object*)0);
        }

    // Does the polynomial (without its constant) equal k times one form?
    final i64 parGridForm(Map* p, Array* form)
        {
        if (p.count() != form.count())
            return (i64)0;
        i64 k = parCoef(p, (String*)form.get((u32)0));
        if (k == (i64)0)
            return (i64)0;
        for (u32 i = (u32)0; i < form.count(); i = i + (u32)1)
            if (parCoef(p, (String*)form.get(i)) != k)
                return (i64)0;
        return k;
        }

    final Array* parForm(string a, string b, string c)
        {
        Array* f = new Array();
        f.add((Object*)String.withCString(a));
        if (b != (string)0) f.add((Object*)String.withCString(b));
        if (c != (string)0) f.add((Object*)String.withCString(c));
        return f;
        }

    // The index as k*i + c when its polynomial is k times the flat index of
    // the point plus a constant: i, x + W*q, and x + W*y in a 2-D grid or
    // x + W*y + W*H*z in a 3-D one (a par$d ivar). As the reference.
    final ParIdx* parGridIndex(IROperand* op, IRValue* iv, IRValue* selfVal, Array* ivars, Map* def)
        {
        bool hasW = false;
        bool threeD = false;
        for (u32 i = (u32)0; i < ivars.count(); i = i + (u32)1)
            {
            String* n = (String*)ivars.get(i);
            if (n.equals(String.withCString("par$w"))) hasW = true;
            if (n.equals(String.withCString("par$d"))) threeD = true;
            }
        if (!hasW)
            return ParIdx.of(false, (i64)0, (i64)0);
        Map* p = parGridPoly(op, iv, selfVal, ivars, def, (u32)0);
        if (p == (Map*)0 || parHasCap(p))
            return ParIdx.of(false, (i64)0, (i64)0);
        i64 c = parCoef(p, String.withCString(""));
        p.remove((Hashable*)String.withCString(""));
        return parGridMatch(p, c, threeD, (i64)-1, (i64)0, (i64)0, (i64)0);
        }

    // The grid index with up to two captured integers in it, as parSymIndex
    // gives the loop form's: k*i + c + m*field (+ m2*field2), the fields in
    // order. As the reference's gridSymIndexOf.
    final ParIdx* parGridSym(IROperand* op, IRValue* iv, IRValue* selfVal, Array* ivars, Map* def)
        {
        bool hasW = false;
        bool threeD = false;
        for (u32 i = (u32)0; i < ivars.count(); i = i + (u32)1)
            {
            String* n = (String*)ivars.get(i);
            if (n.equals(String.withCString("par$w"))) hasW = true;
            if (n.equals(String.withCString("par$d"))) threeD = true;
            }
        if (!hasW)
            return ParIdx.of(false, (i64)0, (i64)0);
        Map* p = parGridPoly(op, iv, selfVal, ivars, def, (u32)0);
        if (p == (Map*)0)
            return ParIdx.of(false, (i64)0, (i64)0);
        Array* slots = new Array();
        Array* ks = p.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            String* m = (String*)ks.get(i);
            if (m.hasPrefix(String.withCString("#")))
                {
                i64 v = (i64)0;
                for (u32 j = (u32)1; j < m.byteLength(); j = j + (u32)1)
                    v = v * (i64)10 + (i64)(m.byteAt(j) - (u8)'0');
                slots.add((Object*)Number.with(v));
                }
            }
        if (slots.count() == (u32)0 || slots.count() > (u32)2)
            return ParIdx.of(false, (i64)0, (i64)0);
        i64 s1 = ((Number*)slots.get((u32)0)).asI64();
        i64 s2 = slots.count() > (u32)1 ? ((Number*)slots.get((u32)1)).asI64() : (i64)0;
        if (slots.count() > (u32)1 && s2 < s1)
            {
            i64 t = s1;
            s1 = s2;
            s2 = t;
            }
        String* k1 = String.withCString("#");
        k1.append(String.withI64(s1));
        i64 m1 = parCoef(p, k1);
        p.remove((Hashable*)k1);
        i64 m2 = (i64)0;
        if (slots.count() > (u32)1)
            {
            String* k2 = String.withCString("#");
            k2.append(String.withI64(s2));
            m2 = parCoef(p, k2);
            p.remove((Hashable*)k2);
            }
        i64 c = parCoef(p, String.withCString(""));
        p.remove((Hashable*)String.withCString(""));
        return parGridMatch(p, c, threeD, s1, m1, slots.count() > (u32)1 ? s2 : (i64)0, m2);
        }

    // k*i + c (+ the captured terms) when p is k times a form of the flat
    // index: i, x + W*q, and x + W*y in a 2-D grid or x + W*y + W*H*z in a
    // 3-D one; a constant grid's `640 * y` renamed first.
    final ParIdx* parGridMatch(Map* p, i64 c, bool threeD, i64 s1, i64 m1, i64 s2, i64 m2)
        {
        // A constant grid: `640 * y + x` is the flat index as `W * y + x` is
        // (the reference's parRenameConstantGrid).
        if (_mGridW > (i64)0)
            {
            i64 cy = parCoef(p, String.withCString("y"));
            if (cy != (i64)0 && cy % _mGridW == (i64)0)
                {
                p.set((Hashable*)String.withCString("Wy"), (Object*)Number.with(parCoef(p, String.withCString("Wy")) + cy / _mGridW));
                p.remove((Hashable*)String.withCString("y"));
                }
            i64 cq = parCoef(p, String.withCString("q"));
            if (cq != (i64)0 && cq % _mGridW == (i64)0)
                {
                p.set((Hashable*)String.withCString("Wq"), (Object*)Number.with(parCoef(p, String.withCString("Wq")) + cq / _mGridW));
                p.remove((Hashable*)String.withCString("q"));
                }
            i64 cz = parCoef(p, String.withCString("z"));
            if (threeD && _mGridH > (i64)0 && cz != (i64)0 && cz % (_mGridW * _mGridH) == (i64)0)
                {
                p.set((Hashable*)String.withCString("HWz"), (Object*)Number.with(parCoef(p, String.withCString("HWz")) + cz / (_mGridW * _mGridH)));
                p.remove((Hashable*)String.withCString("z"));
                }
            }
        Array* forms = new Array();
        forms.add((Object*)parForm("i", (string)0, (string)0));
        forms.add((Object*)parForm("Wq", "x", (string)0));
        if (threeD) forms.add((Object*)parForm("HWz", "Wy", "x"));
        else forms.add((Object*)parForm("Wy", "x", (string)0));
        for (u32 i = (u32)0; i < forms.count(); i = i + (u32)1)
            {
            i64 k = parGridForm(p, (Array*)forms.get(i));
            if (k != (i64)0)
                {
                ParIdx* x = ParIdx.of(true, k, c);
                if (m1 != (i64)0)
                    {
                    x.slot = s1;
                    x.m = m1;
                    x.slot2 = s2;
                    x.m2 = m2;
                    }
                return x;
                }
            }
        return ParIdx.of(false, (i64)0, (i64)0);
        }

    // The work item's index: the phi the loop's guard compares (not simply
    // the first phi, which may be a reduction's accumulator). Mirrors the
    // original.
    final IRValue* parInductionVariable(IRFunc* f, Map* def, IRValue* firstPhi)
        {
        IRValue* ivGuard = (IRValue*)0;
        for (u32 gb = (u32)0; gb < f.blocks().count() && ivGuard == (IRValue*)0; gb = gb + (u32)1) {
            IRBlock* gbb = (IRBlock*)f.blocks().get(gb);
            for (u32 gi = (u32)0; gi < gbb.insns().count() && ivGuard == (IRValue*)0; gi = gi + (u32)1) {
                IRInsn* gb2 = (IRInsn*)gbb.insns().get(gi);
                if (!gb2.isOp(opICmp))
                    continue;
                for (u32 q = (u32)0; q < gb2.ops().count(); q = q + (u32)1) {
                    IROperand* o = (IROperand*)gb2.ops().get(q);
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                        continue;
                    IRInsn* dd = (IRInsn*)def.get((Hashable*)String.withU32(o.val().seq()));
                    if (dd != (IRInsn*)0 && dd.isOp(opPhi))
                        { ivGuard = o.val(); break; }
                }
            }
        }
        return ivGuard != (IRValue*)0 ? ivGuard : firstPhi;
        }
    // The guards as header words, `guard=<offset>:<bytes>:<m>:<d0>:<k>` (as
    // the reference's guardWordsIn).
    final Array* parSplitColons(String* g)
        {
        Array* out = new Array();
        String* cur = new String();
        for (u32 i = (u32)0; i < g.byteLength(); i = i + (u32)1)
            {
            if (g.byteAt(i) == (u8)':')
                {
                out.add((Object*)cur);
                cur = new String();
                }
            else
                cur.appendByte(g.byteAt(i));
            }
        out.add((Object*)cur);
        return out;
        }

    // One side of a guardx word: k:c:offset:bytes:m, offset -1 when the
    // side has no captured integer.
    final void parGuardSide(String* words, IRLayout* lay, Array* p, u32 at)
        {
        String* sl = (String*)p.get(at + (u32)2);
        i64 q = sl.byteLength() > (u32)0 && sl.byteAt((u32)0) == (u8)'-' ? (i64)-1 : parWordI64(sl);
        words.append((String*)p.get(at));
        words.appendCString(":");
        words.append((String*)p.get(at + (u32)1));
        if (q < (i64)0 || q >= (i64)lay.fieldCount())
            {
            words.appendCString(":-1:0:0");
            return;
            }
        words.appendCString(":");
        words.append(String.withU32(lay.offsetAt((u32)q)));
        words.appendCString(":");
        words.append(String.withU32(self.gpuBytes(lay.typeAt((u32)q))));
        words.appendCString(":");
        words.append((String*)p.get(at + (u32)3));
        }

    // ":offset:bytes:m" of a second captured integer, ":-1:0:0" for none.
    final void parGuardTerm(String* words, IRLayout* lay, Array* p, u32 at)
        {
        String* sl = (String*)p.get(at);
        i64 q = sl.byteLength() > (u32)0 && sl.byteAt((u32)0) == (u8)'-' ? (i64)-1 : parWordI64(sl);
        if (q < (i64)0 || q >= (i64)lay.fieldCount())
            {
            words.appendCString(":-1:0:0");
            return;
            }
        words.appendCString(":");
        words.append(String.withU32(lay.offsetAt((u32)q)));
        words.appendCString(":");
        words.append(String.withU32(self.gpuBytes(lay.typeAt((u32)q))));
        words.appendCString(":");
        words.append((String*)p.get(at + (u32)1));
        }

    // The arrw= words for f's narrow array reductions, "<field>:<bytes>:<s|u>"
    // each in aw: the field's offset in the block, as arr= gives it.
    final String* parArrWWords(IRFunc* f, String* aw)
        {
        String* words = String.withCString("");
        if (f.params().count() == (u32)0)
            return words;
        IRLayout* lay = self.mslLayoutOf(mslPointee(((IRValue*)f.params().get((u32)0)).ty()));
        if (lay == (IRLayout*)0)
            return words;
        Array* parts = aw.splitOnByte((u8)44);
        for (u32 i = (u32)0; i < parts.count(); i = i + (u32)1)
            {
            Array* p = parSplitColons((String*)parts.get(i));
            if (p.count() != (u32)3)
                continue;
            u32 k = (u32)parWordI64((String*)p.get((u32)0));
            if (k >= lay.fieldCount())
                continue;
            words.appendFormat(" arrw=%u:%s%s", lay.offsetAt(k), ((String*)p.get((u32)1)).cString(), ((String*)p.get((u32)2)).cString());
            }
        return words;
        }

    final String* parGuardWords(IRFunc* f, Array* guards)
        {
        String* words = String.withCString("");
        if (guards == (Array*)0 || guards.count() == (u32)0 || f.params().count() == (u32)0)
            return words;
        IRLayout* lay = self.mslLayoutOf(mslPointee(((IRValue*)f.params().get((u32)0)).ty()));
        if (lay == (IRLayout*)0)
            return words;
        for (u32 i = (u32)0; i < guards.count(); i = i + (u32)1)
            {
            String* g = (String*)guards.get(i);
            // `guardx=<kw>:<cw>:<offw>:<bytesw>:<mw>:<kr>:<cr>:<offr>:<bytesr>:<mr>`.
            if (g.hasPrefix(String.withCString("x:")))
                {
                Array* p = parSplitColons(g);
                if (p.count() != (u32)9 && p.count() != (u32)13)
                    continue;
                words.appendCString(" guardx=");
                parGuardSide(words, lay, p, (u32)1);
                words.appendCString(":");
                parGuardSide(words, lay, p, (u32)5);
                // A second captured integer a side: offset:bytes:m, after both.
                if (p.count() == (u32)13)
                    {
                    parGuardTerm(words, lay, p, (u32)9);
                    parGuardTerm(words, lay, p, (u32)11);
                    }
                continue;
                }
            // `guardhi=<most items a run may end at>` (#16).
            if (g.hasPrefix(String.withCString("r:")))
                {
                words.appendCString(" guardhi=");
                words.append(g.substringBytes((u32)2, g.byteLength() - (u32)2));
                continue;
                }
            u32 c1 = (u32)0;
            i64 sl = (i64)0;
            while (c1 < g.byteLength() && g.byteAt(c1) != (u8)':')
                {
                sl = sl * (i64)10 + (i64)(g.byteAt(c1) - (u8)'0');
                c1 = c1 + (u32)1;
                }
            if (sl >= (i64)lay.fieldCount())
                continue;
            words.appendCString(" guard=");
            words.append(String.withU32(lay.offsetAt((u32)sl)));
            words.appendCString(":");
            words.append(String.withU32(self.gpuBytes(lay.typeAt((u32)sl))));
            words.append(g.substringBytes(c1, g.byteLength() - c1));
            }
        return words;
        }

    // The field of the block's object that bounds every access in block bb
    // at index vo (#1445): every path into bb passes the true edge of `vo <
    // bound` (ULT or SLT), and bound is loaded from that field. The access
    // is the program's own guarded one, so no element at or past bound is
    // touched. The field's index, or -1. As the reference.
    // The guard `vo < bound` (ULT or SLT) that every path into block cur
    // passes on its true edge (#1445): each edge into cur is that edge, or
    // comes from a block it guards in turn. The same compare on every edge;
    // null when an edge has none (the entry, a loop's back edge past the
    // depth). As the reference.
    final IRInsn* parGuardOf(IRFunc* f, IRBlock* cur, IROperand* vo, Map* def, u32 depth)
        {
        if (depth >= (u32)8)
            return (IRInsn*)0;
        IRInsn* g = (IRInsn*)0;
        u32 edges = (u32)0;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* pb = (IRBlock*)f.blocks().get(b);
            IRInsn* t = pb.term();
            if (t == (IRInsn*)0)
                continue;
            for (u32 q = (u32)0; q < t.ops().count(); q = q + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(q);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() != cur)
                    continue;
                edges = edges + (u32)1;
                IRInsn* e = (IRInsn*)0;
                IROperand* c0 = (IROperand*)t.ops().get((u32)0);
                if (q == (u32)1 && t.isOp(opCondBranch) && c0.kind() == (u8)OPK_USE && c0.val() != (IRValue*)0)
                    {
                    IRInsn* c = (IRInsn*)def.get((Hashable*)String.withU32(c0.val().seq()));
                    if (c != (IRInsn*)0 && c.isOp(opICmp) && c.ops().count() >= (u32)2 && c.pred() != (String*)0
                        && (c.pred().equals(String.withCString("ULT")) || c.pred().equals(String.withCString("SLT"))))
                        {
                        IROperand* a0 = (IROperand*)c.ops().get((u32)0);
                        if (a0.kind() == (u8)OPK_USE && a0.val() != (IRValue*)0 && a0.val().seq() == vo.val().seq())
                            e = c;
                        }
                    }
                if (e == (IRInsn*)0)
                    e = self.parGuardOf(f, pb, vo, def, depth + (u32)1);
                if (e == (IRInsn*)0 || (g != (IRInsn*)0 && g != e))
                    return (IRInsn*)0;
                g = e;
                }
            }
        return edges > (u32)0 ? g : (IRInsn*)0;
        }

    final i64 parGuardField(IRFunc* f, IRBlock* bb, IROperand* vo, IRValue* selfVal, Map* def)
        {
        i64 none = (i64)0 - (i64)1;
        if (vo.kind() != (u8)OPK_USE || vo.val() == (IRValue*)0 || selfVal == (IRValue*)0)
            return none;
        IRInsn* g = self.parGuardOf(f, bb, vo, def, (u32)0);
        if (g == (IRInsn*)0)
            return none;
        IROperand* g0 = (IROperand*)g.ops().get((u32)0);
        IROperand* g1 = (IROperand*)g.ops().get((u32)1);
        if (g0.kind() != (u8)OPK_USE || g0.val() == (IRValue*)0 || g0.val().seq() != vo.val().seq()
            || g1.kind() != (u8)OPK_USE || g1.val() == (IRValue*)0)
            return none;
        IRInsn* ld = (IRInsn*)def.get((Hashable*)String.withU32(g1.val().seq()));
        if (ld == (IRInsn*)0 || !ld.isOp(opLoad) || ld.ops().count() == (u32)0)
            return none;
        IROperand* l0 = (IROperand*)ld.ops().get((u32)0);
        if (l0.kind() != (u8)OPK_USE || l0.val() == (IRValue*)0)
            return none;
        IRInsn* fa = (IRInsn*)def.get((Hashable*)String.withU32(l0.val().seq()));
        if (fa == (IRInsn*)0 || !fa.isOp(opFieldAddr) || fa.ops().count() < (u32)2)
            return none;
        IROperand* f0 = (IROperand*)fa.ops().get((u32)0);
        IROperand* f1 = (IROperand*)fa.ops().get((u32)1);
        if (f0.kind() != (u8)OPK_USE || f0.val() == (IRValue*)0 || f0.val().seq() != selfVal.seq() || f1.kind() != (u8)OPK_IMMI)
            return none;
        return f1.imm();
        }

    final String* parFootprintWords(IRFunc* f, Array* ivars)
        {
        Map* def = new Map();
        Map* phiBlk = new Map();
        IRValue* firstPhi = (IRValue*)0;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ph = (IRInsn*)bb.phis().get(i);
                if (ph.res() == (IRValue*)0)
                    continue;
                def.set((Hashable*)String.withU32(ph.res().seq()), (Object*)ph);
                phiBlk.set((Hashable*)String.withU32(ph.res().seq()), (Object*)bb);
                if (firstPhi == (IRValue*)0)
                    firstPhi = ph.res();
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0)
                    def.set((Hashable*)String.withU32(ip.res().seq()), (Object*)ip);
                }
            }
        if (firstPhi == (IRValue*)0 || f.params().count() == (u32)0)
            return String.withCString("");
        IRValue* iv = parInductionVariable(f, def, firstPhi);
        IRValue* selfVal = (IRValue*)f.params().get((u32)0);
        // Per buffer, in first-seen order: k, the lowest and highest c, and
        // whether every access was affine with that k.
        Array* order = new Array();
        Map* fpK = new Map();
        Map* fpLo = new Map();
        Map* fpHi = new Map();
        Map* fpOk = new Map();
        // The field bounding every access to a buffer (fpcap=, #1445), or -1.
        Map* capFld = new Map();
        // A grid's rows (#776): per buffer, the field of K when every access
        // is y * K + k (k counting over [0, K)), else -1.
        Map* rowFld = new Map();
        // And whether every item walks all of its rows (whole=).
        Map* rowWhole = new Map();
        // whole=<k> (an outlined block only: C's malloc'd arrays are in no
        // registry, so the runtime sizes them from the footprint): accesses
        // that run for every item reach both ends of the array's footprint,
        // so the program itself touches all of it. The reference has no
        // outliner.
        // Written blocks too (#776): an array from new under 64 KB is in no
        // registry either, so a GPU sizes it from its footprint.
        Map* every = (Map*)0;
        if (iv != (IRValue*)0)
            {
            IRBlock* hb = (IRBlock*)phiBlk.get((Hashable*)String.withU32(iv.seq()));
            if (hb != (IRBlock*)0)
                every = parEveryItemBlocks(f, hb);
            }
        Map* onceLo = new Map();
        Map* onceHi = new Map();
        // An array of structs the GPU holds as words: its footprint, counted
        // in elements, is that many words an element (#146 follow-up). Per
        // buffer, the words an element, -1 where its accesses disagree. As the
        // reference.
        Map* perElem = new Map();
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                u16 oc = ip.opc();
                bool isStore = oc == opStore || oc == opStoreVolatile;
                bool isLoad = oc == opLoad || oc == opLoadVolatile;
                if ((!isStore && !isLoad) || ip.ops().count() == (u32)0)
                    continue;
                IROperand* a0 = (IROperand*)ip.ops().get((u32)0);
                if (a0.kind() != (u8)OPK_USE)
                    continue;
                IRInsn* ea = (IRInsn*)def.get((Hashable*)String.withU32(a0.val().seq()));
                // A field (a nested one too) of an element of an array of
                // structs: the element's address, counted in structs.
                i64 elWords = (i64)1;
                for (u32 d = (u32)0; d < (u32)4 && ea != (IRInsn*)0 && ea.isOp(opFieldAddr) && ea.ops().count() >= (u32)1
                                     && ((IROperand*)ea.ops().get((u32)0)).kind() == (u8)OPK_USE; d = d + (u32)1)
                    {
                    IRInsn* up = (IRInsn*)def.get((Hashable*)String.withU32(((IROperand*)ea.ops().get((u32)0)).val().seq()));
                    String* st = up != (IRInsn*)0 && up.res() != (IRValue*)0 ? self.mslPointee(up.res().ty()) : (String*)0;
                    IRLayout* sl = st != (String*)0 && IRType.isAgg(st) ? self.mslLayoutOf(st) : (IRLayout*)0;
                    if (up != (IRInsn*)0 && up.isOp(opElementAddr) && sl != (IRLayout*)0 && !sl.isArray()
                        && self.parWordOf(st) != (String*)0)
                        {
                        u32 ww = self.gpuBytes(self.parWordOf(st));
                        elWords = ww != (u32)0 && sl.size() % ww == (u32)0 ? (i64)(sl.size() / ww) : (i64)0 - (i64)1;
                        ea = up;
                        break;
                        }
                    ea = up;
                    }
                if (ea == (IRInsn*)0 || !ea.isOp(opElementAddr) || ea.ops().count() < 2 || elWords < (i64)0)
                    continue;
                // Element addresses of one type nested (a row of C's a[R][C],
                // then its element; a flattened struct's element, then its
                // field; an element of a pointer to an element): their
                // indices summed, into the array outermost.
                IROperand* baseOp = (IROperand*)ea.ops().get((u32)0);
                Array* terms = new Array();
                terms.add(ea.ops().get((u32)1));
                for (u32 dd = (u32)0; dd < (u32)4 && baseOp.kind() == (u8)OPK_USE; dd = dd + (u32)1)
                    {
                    IRInsn* inner = (IRInsn*)def.get((Hashable*)String.withU32(baseOp.val().seq()));
                    if (inner == (IRInsn*)0 || !inner.isOp(opElementAddr) || inner.ops().count() < 2
                        || inner.res() == (IRValue*)0 || ea.res() == (IRValue*)0 || !inner.res().ty().equals(ea.res().ty()))
                        break;
                    terms.add(inner.ops().get((u32)1));
                    baseOp = (IROperand*)inner.ops().get((u32)0);
                    }
                // Through pointer casts that keep the element's width (the C
                // path casts its untyped pointers where they are used);
                // through one to another width, the indices count other
                // units.
                IROperand* at = baseOp;
                bool castOk = true;
                for (u32 g = (u32)0; g < (u32)8 && castOk && at.kind() == (u8)OPK_USE; g = g + (u32)1)
                    {
                    IRInsn* c = (IRInsn*)def.get((Hashable*)String.withU32(at.val().seq()));
                    if (c == (IRInsn*)0 || !c.isOp(opBitcast))
                        break;
                    IROperand* c0 = c.ops().count() == (u32)1 ? (IROperand*)c.ops().get((u32)0) : (IROperand*)0;
                    IRInsn* src = c0 != (IROperand*)0 && c0.kind() == (u8)OPK_USE ? (IRInsn*)def.get((Hashable*)String.withU32(c0.val().seq())) : (IRInsn*)0;
                    u32 wd = c.res() != (IRValue*)0 ? parPointeeWidth(c.res().ty()) : (u32)0;
                    castOk = src != (IRInsn*)0 && src.res() != (IRValue*)0 && wd != (u32)0 && wd == parPointeeWidth(src.res().ty());
                    if (c.ops().count() > (u32)0)
                        at = (IROperand*)c.ops().get((u32)0);
                    }
                if (at.kind() == (u8)OPK_USE)
                    {
                    IRInsn* c = (IRInsn*)def.get((Hashable*)String.withU32(at.val().seq()));
                    if (c != (IRInsn*)0 && c.isOp(opBitcast))
                        castOk = false;
                    }
                String* buf = castOk ? parBufferOf(at, selfVal, ivars, def) : (String*)0;
                if (buf == (String*)0)
                    {
                    // An element of an array reached some other way (deeper,
                    // through an element of another type, or a cast to
                    // another width): that array has no footprint.
                    String* root = parRootBufferOf(baseOp, selfVal, ivars, def);
                    if (root != (String*)0 && fpOk.get((Hashable*)root) == (Object*)0)
                        {
                        order.add((Object*)root);
                        fpK.set((Hashable*)root, (Object*)Number.withI64((i64)0));
                        fpLo.set((Hashable*)root, (Object*)Number.withI64((i64)0));
                        fpHi.set((Hashable*)root, (Object*)Number.withI64((i64)0));
                        rowFld.set((Hashable*)root, (Object*)Number.withI64((i64)-1));
                        rowWhole.set((Hashable*)root, (Object*)Number.with((u32)0));
                        }
                    if (root != (String*)0)
                        {
                        fpOk.set((Hashable*)root, (Object*)Number.withI64((i64)0));
                        rowFld.set((Hashable*)root, (Object*)Number.withI64((i64)-1));
                        }
                    continue;
                    }
                ParIdx* px = (ParIdx*)0;
                i64 rlo = (i64)0;
                i64 rhi = (i64)0;
                if (terms.count() == (u32)1)
                    {
                    px = parIndex((IROperand*)ea.ops().get((u32)1), iv, def, (u32)0);
                    if (!px.affine)
                        px = parGridIndex((IROperand*)ea.ops().get((u32)1), iv, selfVal, ivars, def);
                    rlo = px.c;
                    rhi = px.c;
                    }
                // Else, or where that is not affine: k * i plus terms whose
                // range is known (an inner counting loop's counter).
                if (px == (ParIdx*)0 || !px.affine)
                    {
                    i64 rk = (i64)0;
                    bool ok = true;
                    rlo = (i64)0;
                    rhi = (i64)0;
                    for (u32 q = (u32)0; q < terms.count() && ok; q = q + (u32)1)
                        {
                        i64 tk = (i64)0;
                        i64 tl = (i64)0;
                        i64 th = (i64)0;
                        ok = parRangeIndex(f, (IROperand*)terms.get(q), iv, def, phiBlk, bb, (u32)0, &tk, &tl, &th);
                        rk = rk + tk;
                        rlo = rlo + tl;
                        rhi = rhi + th;
                        }
                    px = ParIdx.of(ok, rk, rlo);
                    }
                // The accesses that run for every item, by their lowest and
                // highest offset (with the footprint's k).
                if (every != (Map*)0 && every.get((Hashable*)bb.name()) != (Object*)0 && px.affine && px.k != (i64)0)
                    {
                    String* kk = String.withFormat("%s:%ld", buf.cString(), px.k);
                    Number* ol = (Number*)onceLo.get((Hashable*)kk);
                    Number* oh = (Number*)onceHi.get((Hashable*)kk);
                    if (ol == (Number*)0 || rlo < ol.asI64())
                        onceLo.set((Hashable*)kk, (Object*)Number.withI64(rlo));
                    if (oh == (Number*)0 || rhi > oh.asI64())
                        onceHi.set((Hashable*)kk, (Object*)Number.withI64(rhi));
                    }
                i64 rowF = (i64)-1;
                if (terms.count() == (u32)1 && (px == (ParIdx*)0 || !px.affine))
                    rowF = parRowField((IROperand*)ea.ops().get((u32)1), iv, selfVal, ivars, def, phiBlk);
                // Whole: the access runs on every pass of an inner loop that
                // runs for every item, counting by one over all of [0, K).
                bool rw = rowF >= (i64)0 && every != (Map*)0 && _parRowHead != (IRBlock*)0 && _parRowStep == (i64)1
                          && every.get((Hashable*)_parRowHead.name()) != (Object*)0;
                // The inner loop's body is one block, the header's true edge,
                // straight back to the header: the access runs every pass.
                if (rw)
                    {
                    IRInsn* ht = _parRowHead.term();
                    IRInsn* bt = bb.term();
                    rw = ht != (IRInsn*)0 && ht.isOp(opCondBranch) && ht.ops().count() >= (u32)3
                         && ((IROperand*)ht.ops().get((u32)1)).kind() == (u8)OPK_BLOCK && ((IROperand*)ht.ops().get((u32)1)).blk() == bb
                         && bt != (IRInsn*)0 && bt.isOp(opBranch) && bt.ops().count() == (u32)1
                         && ((IROperand*)bt.ops().get((u32)0)).kind() == (u8)OPK_BLOCK && ((IROperand*)bt.ops().get((u32)0)).blk() == _parRowHead;
                    }
                if (rowFld.get((Hashable*)buf) == (Object*)0)
                    {
                    rowFld.set((Hashable*)buf, (Object*)Number.withI64(rowF));
                    rowWhole.set((Hashable*)buf, (Object*)Number.with(rw ? (u32)1 : (u32)0));
                    }
                else
                    {
                    if (((Number*)rowFld.get((Hashable*)buf)).asI64() != rowF)
                        rowFld.set((Hashable*)buf, (Object*)Number.withI64((i64)-1));
                    if (rw)
                        rowWhole.set((Hashable*)buf, (Object*)Number.with((u32)1));
                    }
                i64 gf = terms.count() == (u32)1 ? parGuardField(f, bb, (IROperand*)ea.ops().get((u32)1), selfVal, def) : (i64)0 - (i64)1;
                Number* gk = (Number*)capFld.get((Hashable*)buf);
                if (gk == (Number*)0)
                    capFld.set((Hashable*)buf, (Object*)Number.withI64(gf));
                else if (gk.asI64() != gf)
                    capFld.set((Hashable*)buf, (Object*)Number.withI64((i64)0 - (i64)1));
                Number* pk = (Number*)perElem.get((Hashable*)buf);
                if (pk == (Number*)0)
                    perElem.set((Hashable*)buf, (Object*)Number.withI64(elWords));
                else if (pk.asI64() != elWords)
                    perElem.set((Hashable*)buf, (Object*)Number.withI64((i64)0 - (i64)1));
                if (fpOk.get((Hashable*)buf) == (Object*)0)
                    {
                    order.add((Object*)buf);
                    fpK.set((Hashable*)buf, (Object*)Number.withI64(px.k));
                    fpLo.set((Hashable*)buf, (Object*)Number.withI64(rlo));
                    fpHi.set((Hashable*)buf, (Object*)Number.withI64(rhi));
                    fpOk.set((Hashable*)buf, (Object*)Number.withI64(px.affine && px.k != (i64)0 ? (i64)1 : (i64)0));
                    continue;
                    }
                if (!px.affine || px.k == (i64)0 || px.k != ((Number*)fpK.get((Hashable*)buf)).asI64())
                    fpOk.set((Hashable*)buf, (Object*)Number.withI64((i64)0));
                else
                    {
                    if (rlo < ((Number*)fpLo.get((Hashable*)buf)).asI64())
                        fpLo.set((Hashable*)buf, (Object*)Number.withI64(rlo));
                    if (rhi > ((Number*)fpHi.get((Hashable*)buf)).asI64())
                        fpHi.set((Hashable*)buf, (Object*)Number.withI64(rhi));
                    }
                }
            }
        String* words = new String();
        String* wholes = new String();
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            String* buf = (String*)order.get(i);
            Number* pn = (Number*)perElem.get((Hashable*)buf);
            i64 pe = pn != (Number*)0 ? pn.asI64() : (i64)1;
            // Accesses that count the array in structs and in words both, or
            // a struct that is not whole words: no footprint. As the reference.
            if (pe < (i64)0)
                continue;
            if (pe > (i64)1)
                {
                if (((Number*)fpOk.get((Hashable*)buf)).asI64() == (i64)0)
                    continue;
                u32 sat = (u32)0;
                bool sfound = false;
                for (u32 j = (u32)0; j < ivars.count() && !sfound; j = j + (u32)1)
                    if (((String*)ivars.get(j)).equals(buf))
                        { sat = j; sfound = true; }
                if (sfound && sat >= (u32)2)
                    {
                    words.appendCString(" fp=");
                    words.append(String.withU32(sat - (u32)2));
                    words.appendCString(":"); words.append(String.withI64(((Number*)fpK.get((Hashable*)buf)).asI64() * pe));
                    words.appendCString(":"); words.append(String.withI64(((Number*)fpLo.get((Hashable*)buf)).asI64() * pe));
                    words.appendCString(":"); words.append(String.withI64((((Number*)fpHi.get((Hashable*)buf)).asI64() + (i64)1) * pe));
                    }
                continue;
                }
            if (((Number*)fpOk.get((Hashable*)buf)).asI64() == (i64)0)
                {
                String* rw = parRowWord(f, buf, ivars, ((Number*)rowFld.get((Hashable*)buf)).asI64());
                words.append(rw);
                if (rw.byteLength() > (u32)0 && ((Number*)rowWhole.get((Hashable*)buf)).asU32() != (u32)0)
                    {
                    u32 ra = (u32)0;
                    for (u32 j = (u32)0; j < ivars.count(); j = j + (u32)1)
                        if (((String*)ivars.get(j)).equals(buf))
                            ra = j;
                    wholes.appendCString(" whole=");
                    wholes.append(String.withU32(ra - (u32)2));
                    }
                continue;
                }
            u32 at = (u32)0;
            bool found = false;
            for (u32 j = (u32)0; j < ivars.count() && !found; j = j + (u32)1)
                if (((String*)ivars.get(j)).equals(buf))
                    { at = j; found = true; }
            // A captured array is ivar 2 + <index> (after lo and hi); a
            // global is named as the glob= word names it.
            if (found && at < (u32)2)
                continue;
            words.appendCString(found ? " fp=" : " gfp=");
            if (found)
                words.append(String.withU32(at - (u32)2));
            else
                words.append(buf);
            words.appendCString(":"); words.append(String.withI64(((Number*)fpK.get((Hashable*)buf)).asI64()));
            words.appendCString(":"); words.append(String.withI64(((Number*)fpLo.get((Hashable*)buf)).asI64()));
            words.appendCString(":"); words.append(String.withI64(((Number*)fpHi.get((Hashable*)buf)).asI64() + (i64)1));
            // Every access behind `index < bound`, bound a field of the
            // block's object: the footprint ends at bound (#1445).
            Number* cf = (Number*)capFld.get((Hashable*)buf);
            if (found && cf != (Number*)0 && cf.asI64() >= (i64)0)
                {
                IRLayout* clay = self.mslLayoutOf(mslPointee(selfVal.ty()));
                if (clay != (IRLayout*)0 && cf.asI64() < (i64)clay.fieldCount())
                    {
                    words.appendCString(" fpcap=");
                    words.append(String.withU32(at - (u32)2));
                    words.appendCString(":");
                    words.append(String.withU32(clay.offsetAt((u32)cf.asI64())));
                    words.appendCString(":");
                    words.append(String.withU32(self.gpuBytes(clay.typeAt((u32)cf.asI64()))));
                    }
                }
            String* kk = String.withFormat("%s:%ld", buf.cString(), ((Number*)fpK.get((Hashable*)buf)).asI64());
            Number* ol = (Number*)onceLo.get((Hashable*)kk);
            Number* oh = (Number*)onceHi.get((Hashable*)kk);
            if (found && ol != (Number*)0 && oh != (Number*)0 && ol.asI64() == ((Number*)fpLo.get((Hashable*)buf)).asI64()
                && oh.asI64() == ((Number*)fpHi.get((Hashable*)buf)).asI64())
                {
                wholes.appendCString(" whole=");
                wholes.append(String.withU32(at - (u32)2));
                }
            }
        words.append(wholes);
        return words;
        }

    // fpr=<k>:<woff>:<koff> for captured array k when its rows are its
    // footprint (rowF the field of K, else -1): the runtime reads the grid's
    // width and K at those offsets in the block's object and takes rows
    // lo / W to (hi - 1) / W, each K elements (#776). "" otherwise.
    final String* parRowWord(IRFunc* f, String* buf, Array* ivars, i64 rowF)
        {
        if (rowF < (i64)0 || f.params().count() == (u32)0)
            return String.withCString("");
        u32 at = (u32)$FFFFFFFF;
        u32 wAt = (u32)$FFFFFFFF;
        for (u32 j = (u32)0; j < ivars.count(); j = j + (u32)1)
            {
            String* n = (String*)ivars.get(j);
            if (n.equals(buf)) at = j;
            if (n.equals(String.withCString("par$w"))) wAt = j;
            }
        if (at == (u32)$FFFFFFFF || at < (u32)2 || wAt == (u32)$FFFFFFFF)
            return String.withCString("");
        IRLayout* lay = self.mslLayoutOf(mslPointee(((IRValue*)f.params().get((u32)0)).ty()));
        if (lay == (IRLayout*)0 || (u32)rowF >= lay.fieldCount() || wAt + (u32)1 >= lay.fieldCount())
            return String.withCString("");
        String* w = String.withCString(" fpr=");
        w.append(String.withU32(at - (u32)2));
        w.appendCString(":");
        w.append(String.withU32(lay.offsetAt(wAt + (u32)1)));
        w.appendCString(":");
        w.append(String.withU32(lay.offsetAt((u32)rowF)));
        return w;
        }

    // The field of K when op is y * K + k in a 2-D grid: y the point's row,
    // K a captured integer, k an inner loop's counter from 0 while below that
    // same K, tested before its body. -1 for any other index (#776). As the
    // reference's rowFieldOf.
    final i64 parRowField(IROperand* op, IRValue* iv, IRValue* selfVal, Array* ivars, Map* def, Map* phiBlk)
        {
        bool hasW = false;
        for (u32 i = (u32)0; i < ivars.count(); i = i + (u32)1)
            {
            String* n = (String*)ivars.get(i);
            if (n.equals(String.withCString("par$w"))) hasW = true;
            if (n.equals(String.withCString("par$d"))) return (i64)-1;
            }
        if (!hasW || iv == (IRValue*)0)
            return (i64)-1;
        _parRowHead = (IRBlock*)0;
        _parRowStep = (i64)0;
        IRInsn* d = parStripExt(op, def);
        if (d == (IRInsn*)0 || !d.isOp(opAdd) || d.ops().count() != (u32)2)
            return (i64)-1;
        for (u32 s = (u32)0; s < (u32)2; s = s + (u32)1)
            {
            IRInsn* m = parStripExt((IROperand*)d.ops().get(s), def);
            if (m == (IRInsn*)0 || !m.isOp(opMul) || m.ops().count() != (u32)2)
                continue;
            for (u32 t = (u32)0; t < (u32)2; t = t + (u32)1)
                {
                Map* py = parGridPoly((IROperand*)m.ops().get(t), iv, selfVal, ivars, def, (u32)0);
                Map* pk = parGridPoly((IROperand*)m.ops().get((u32)1 - t), iv, selfVal, ivars, def, (u32)0);
                if (py == (Map*)0 || pk == (Map*)0 || !(parIsAtom(py, "y") || parIsAtom(py, "q")))
                    continue;
                i64 fld = parCapAtom(pk);
                if (fld < (i64)0)
                    continue;
                if (parCounterBelow((IROperand*)d.ops().get((u32)1 - s), fld, iv, selfVal, ivars, def, phiBlk))
                    return fld;
                }
            }
        return (i64)-1;
        }

    // The instruction behind op, through width changes; 0 for no instruction.
    final IRInsn* parStripExt(IROperand* op, Map* def)
        {
        IROperand* at = op;
        for (u32 g = (u32)0; g < (u32)4; g = g + (u32)1)
            {
            if (at.kind() != (u8)OPK_USE || at.val() == (IRValue*)0)
                return (IRInsn*)0;
            IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(at.val().seq()));
            if (d == (IRInsn*)0)
                return (IRInsn*)0;
            if (!(d.isOp(opZExt) || d.isOp(opSExt)) || d.ops().count() == (u32)0)
                return d;
            at = (IROperand*)d.ops().get((u32)0);
            }
        return (IRInsn*)0;
        }

    // The field of a polynomial that is one captured integer ("#<field>"
    // times 1), else -1.
    final i64 parCapAtom(Map* p)
        {
        if (p.count() != (u32)1)
            return (i64)-1;
        String* k = (String*)p.allKeys().get((u32)0);
        if (!k.hasPrefix(String.withCString("#")) || parCoef(p, k) != (i64)1)
            return (i64)-1;
        i64 v = (i64)0;
        for (u32 j = (u32)1; j < k.byteLength(); j = j + (u32)1)
            v = v * (i64)10 + (i64)(k.byteAt(j) - (u8)'0');
        return v;
        }

    // Whether op is an inner loop's counter: a phi in its loop's header, from
    // 0, stepped by a positive constant, the header's test `phi < K` (K the
    // captured field fld) with the body on its true edge.
    final bool parCounterBelow(IROperand* op, i64 fld, IRValue* iv, IRValue* selfVal, Array* ivars, Map* def, Map* phiBlk)
        {
        IRInsn* ph = parStripExt(op, def);
        if (ph == (IRInsn*)0 || !ph.isOp(opPhi) || ph.ops().count() != (u32)4 || ph.res() == (IRValue*)0 || ph.res() == iv)
            return false;
        IRValue* pv = ph.res();
        IRBlock* H = (IRBlock*)phiBlk.get((Hashable*)String.withU32(pv.seq()));
        if (H == (IRBlock*)0)
            return false;
        bool zero = false;
        bool stepped = false;
        i64 stepBy = (i64)0;
        for (u32 e = (u32)0; e < (u32)2; e = e + (u32)1)
            {
            IROperand* ev = (IROperand*)ph.ops().get(e * (u32)2 + (u32)1);
            if (ev.kind() == (u8)OPK_IMMI)
                {
                zero = zero || ev.imm() == (i64)0;
                continue;
                }
            // Through width changes: xc writes 0 as a byte, widened.
            IRInsn* ed = parStripExt(ev, def);
            if (ed == (IRInsn*)0)
                return false;
            if (ed.isOp(opConst) && ((IROperand*)ed.ops().get((u32)0)).kind() == (u8)OPK_IMMI)
                {
                zero = zero || ((IROperand*)ed.ops().get((u32)0)).imm() == (i64)0;
                continue;
                }
            IROperand* a0 = ed.ops().count() == (u32)2 ? (IROperand*)ed.ops().get((u32)0) : (IROperand*)0;
            IROperand* a1 = ed.ops().count() == (u32)2 ? (IROperand*)ed.ops().get((u32)1) : (IROperand*)0;
            i64 st = (i64)0;
            if (a1 != (IROperand*)0 && a1.kind() == (u8)OPK_IMMI)
                st = a1.imm();
            else if (a1 != (IROperand*)0 && a1.kind() == (u8)OPK_USE)
                {
                IRInsn* sd = parStripExt(a1, def);
                if (sd != (IRInsn*)0 && sd.isOp(opConst) && ((IROperand*)sd.ops().get((u32)0)).kind() == (u8)OPK_IMMI)
                    st = ((IROperand*)sd.ops().get((u32)0)).imm();
                }
            if (ed.isOp(opAdd) && a0 != (IROperand*)0 && a0.kind() == (u8)OPK_USE && a0.val() == pv && st > (i64)0)
                {
                stepped = true;
                stepBy = st;
                continue;
                }
            return false;
            }
        if (!zero || !stepped)
            return false;
        IRInsn* t = H.term();
        if (t == (IRInsn*)0 || !t.isOp(opCondBranch) || t.ops().count() < 3)
            return false;
        IROperand* c0 = (IROperand*)t.ops().get((u32)0);
        IRInsn* g = c0.kind() == (u8)OPK_USE ? (IRInsn*)def.get((Hashable*)String.withU32(c0.val().seq())) : (IRInsn*)0;
        if (g == (IRInsn*)0 || !g.isOp(opICmp) || g.ops().count() < 2 || g.pred() == (String*)0)
            return false;
        if (!(g.pred().equals(String.withCString("ULT")) || g.pred().equals(String.withCString("SLT"))))
            return false;
        IROperand* g0 = (IROperand*)g.ops().get((u32)0);
        if (g0.kind() != (u8)OPK_USE || g0.val() != pv)
            return false;
        Map* pb = parGridPoly((IROperand*)g.ops().get((u32)1), iv, selfVal, ivars, def, (u32)0);
        if (pb == (Map*)0 || parCapAtom(pb) != fld)
            return false;
        _parRowHead = H;
        _parRowStep = stepBy;
        return true;
        }

    // The blocks of f's item loop (through H, the induction phi's block) that
    // run once for every item: those on every path from H to the loop's one
    // back edge, when the loop is left only from H or from that back edge's
    // block. 0 for any other shape (a break, a second back edge, a switch).
    final Map* parEveryItemBlocks(IRFunc* f, IRBlock* H)
        {
        Map* fwd = new Map();
        Array* work = new Array();
        fwd.set((Hashable*)H.name(), (Object*)H);
        work.add((Object*)H);
        for (u32 w = (u32)0; w < work.count(); w = w + (u32)1)
            {
            IRInsn* t = ((IRBlock*)work.get(w)).term();
            if (t == (IRInsn*)0)
                continue;
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() == (u8)OPK_BLOCK && fwd.get((Hashable*)o.blk().name()) == (Object*)0)
                    {
                    fwd.set((Hashable*)o.blk().name(), (Object*)o.blk());
                    work.add((Object*)o.blk());
                    }
                }
            }
        // The blocks that reach H, among those H reaches: the loop.
        Map* loop = new Map();
        loop.set((Hashable*)H.name(), (Object*)H);
        bool grew = true;
        while (grew)
            {
            grew = false;
            for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)f.blocks().get(b);
                if (fwd.get((Hashable*)bb.name()) == (Object*)0 || loop.get((Hashable*)bb.name()) != (Object*)0 || bb.term() == (IRInsn*)0)
                    continue;
                for (u32 k = (u32)0; k < bb.term().ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)bb.term().ops().get(k);
                    if (o.kind() == (u8)OPK_BLOCK && loop.get((Hashable*)o.blk().name()) != (Object*)0)
                        {
                        loop.set((Hashable*)bb.name(), (Object*)bb);
                        grew = true;
                        break;
                        }
                    }
                }
            }
        // One back edge (its block, the latch) and every way out from H or
        // the latch.
        IRBlock* latch = (IRBlock*)0;
        u32 latches = (u32)0;
        IRBlock* exitFrom = (IRBlock*)0;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            if (loop.get((Hashable*)bb.name()) == (Object*)0)
                continue;
            IRInsn* t = bb.term();
            if (t == (IRInsn*)0 || (!t.isOp(opBranch) && !t.isOp(opCondBranch)))
                return (Map*)0;
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK)
                    continue;
                if (o.blk() == H)
                    {
                    if (latch != bb)
                        latches = latches + (u32)1;
                    latch = bb;
                    }
                else if (loop.get((Hashable*)o.blk().name()) == (Object*)0)
                    {
                    if (exitFrom != (IRBlock*)0 && exitFrom != bb)
                        return (Map*)0;
                    exitFrom = bb;
                    }
                }
            }
        if (latches != (u32)1 || exitFrom == (IRBlock*)0 || (exitFrom != H && exitFrom != latch))
            return (Map*)0;
        // A block runs for every item when the latch cannot be reached from
        // H without passing through it.
        Map* once = new Map();
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* cand = (IRBlock*)f.blocks().get(b);
            if (loop.get((Hashable*)cand.name()) == (Object*)0)
                continue;
            if (cand == H || cand == latch)
                {
                once.set((Hashable*)cand.name(), (Object*)cand);
                continue;
                }
            Map* seen = new Map();
            Array* q = new Array();
            seen.set((Hashable*)H.name(), (Object*)H);
            q.add((Object*)H);
            bool reached = false;
            for (u32 w = (u32)0; w < q.count() && !reached; w = w + (u32)1)
                {
                IRInsn* t = ((IRBlock*)q.get(w)).term();
                for (u32 k = (u32)0; k < t.ops().count() && !reached; k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)t.ops().get(k);
                    if (o.kind() != (u8)OPK_BLOCK || o.blk() == cand || o.blk() == H
                        || loop.get((Hashable*)o.blk().name()) == (Object*)0 || seen.get((Hashable*)o.blk().name()) != (Object*)0)
                        continue;
                    if (o.blk() == latch)
                        reached = true;
                    seen.set((Hashable*)o.blk().name(), (Object*)o.blk());
                    q.add((Object*)o.blk());
                    }
                }
            if (!reached)
                once.set((Hashable*)cand.name(), (Object*)cand);
            }
        return once;
        }

    // The buffer an address is derived from by element addresses and pointer
    // casts of any type, or nil. As the reference's rootBufferOf.
    final String* parRootBufferOf(IROperand* base, IRValue* selfVal, Array* ivars, Map* def)
        {
        IROperand* at = base;
        for (u32 g = (u32)0; g < (u32)16 && at.kind() == (u8)OPK_USE; g = g + (u32)1)
            {
            String* buf = parBufferOf(at, selfVal, ivars, def);
            if (buf != (String*)0)
                return buf;
            IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(at.val().seq()));
            if (d == (IRInsn*)0 || (!d.isOp(opElementAddr) && !d.isOp(opBitcast)) || d.ops().count() == (u32)0)
                return (String*)0;
            at = (IROperand*)d.ops().get((u32)0);
            }
        return (String*)0;
        }

    // A pointer type's scalar pointee's width; 0 for any other type. As the
    // reference's parPointeeWidth.
    static u32 parPointeeWidth(String* t)
        {
        if (t == (String*)0 || !IRType.isPtr(t))
            return (u32)0;
        String* p = IRType.of(t).sub();
        return p == (String*)0 ? (u32)0 : IRType.bytes(p);
        }

    // Whether every path from f's entry to b passes through t, and t's one
    // predecessor is h: a value h tests is known on t's side of the test in
    // b. As the reference's parOnlyThrough.
    final bool parOnlyThrough(IRFunc* f, IRBlock* t, IRBlock* h, IRBlock* b)
        {
        if (f.blocks().count() == (u32)0 || b == (IRBlock*)0 || t == h)
            return false;
        u32 preds = (u32)0;
        for (u32 i = (u32)0; i < f.blocks().count(); i = i + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(i);
            IRInsn* tt = bb.term();
            if (tt == (IRInsn*)0)
                continue;
            for (u32 k = (u32)0; k < tt.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)tt.ops().get(k);
                if (o.kind() == (u8)OPK_BLOCK && o.blk() == t)
                    {
                    if (bb != h)
                        return false;
                    preds = preds + (u32)1;
                    }
                }
            }
        if (preds != (u32)1)
            return false;
        if (b == t)
            return true;
        IRBlock* entry = (IRBlock*)f.blocks().get((u32)0);
        if (entry == t || entry == b)
            return false;
        Map* seen = new Map();
        Array* work = new Array();
        seen.set((Hashable*)entry.name(), (Object*)entry);
        work.add((Object*)entry);
        for (u32 w = (u32)0; w < work.count(); w = w + (u32)1)
            {
            IRInsn* tt = ((IRBlock*)work.get(w)).term();
            if (tt == (IRInsn*)0)
                continue;
            for (u32 k = (u32)0; k < tt.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)tt.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0 || o.blk() == t || seen.get((Hashable*)o.blk().name()) != (Object*)0)
                    continue;
                if (o.blk() == b)
                    return false;
                seen.set((Hashable*)o.blk().name(), (Object*)o.blk());
                work.add((Object*)o.blk());
                }
            }
        return true;
        }

    // The immediate value of op (an immediate or a Const), in v[0].
    final bool parImmOf(IROperand* op, Map* def, i64* v)
        {
        if (op.kind() == (u8)OPK_IMMI)
            {
            v[0] = op.imm();
            return true;
            }
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            return false;
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(op.val().seq()));
        // A constant widened (`ZExt` of `Const #256:U16`, as the lowering
        // writes a literal of a narrower type): the same value, where a zero
        // extension keeps a non-negative one (#1445). As the reference.
        if (d != (IRInsn*)0 && (d.isOp(opZExt) || d.isOp(opSExt)) && d.ops().count() == (u32)1)
            {
            i64 w = (i64)0;
            if (!parImmOf((IROperand*)d.ops().get((u32)0), def, &w) || (d.isOp(opZExt) && w < (i64)0))
                return false;
            v[0] = w;
            return true;
            }
        if (d == (IRInsn*)0 || !d.isOp(opConst) || d.ops().count() == (u32)0 || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_IMMI)
            return false;
        v[0] = ((IROperand*)d.ops().get((u32)0)).imm();
        return true;
        }

    // An index term as k * i plus a value in [lo, hi], where block at uses
    // it: a constant, i, an extension or sum or difference of such, a product
    // with a constant, or an inner counting loop's induction phi.
    final bool parRangeIndex(IRFunc* f, IROperand* op, IRValue* iv, Map* def, Map* phiBlk, IRBlock* at, u32 depth, i64* k, i64* lo, i64* hi)
        {
        k[0] = (i64)0;
        if (depth > (u32)16)
            return false;
        if (op.kind() == (u8)OPK_IMMI)
            {
            lo[0] = op.imm();
            hi[0] = op.imm();
            return true;
            }
        if (op.kind() != (u8)OPK_USE || op.val() == (IRValue*)0)
            return false;
        if (op.val().seq() == iv.seq())
            {
            k[0] = (i64)1;
            lo[0] = (i64)0;
            hi[0] = (i64)0;
            return true;
            }
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(op.val().seq()));
        if (d == (IRInsn*)0 || d.ops().count() == (u32)0)
            return false;
        u16 o = d.opc();
        IROperand* o0 = (IROperand*)d.ops().get((u32)0);
        if (o == opConst)
            {
            if (o0.kind() != (u8)OPK_IMMI)
                return false;
            lo[0] = o0.imm();
            hi[0] = o0.imm();
            return true;
            }
        if (o == opZExt || o == opSExt || o == opCopy)
            {
            if (!parRangeIndex(f, o0, iv, def, phiBlk, at, depth + (u32)1, k, lo, hi))
                return false;
            return o != opZExt || (lo[0] >= (i64)0 && k[0] == (i64)0);
            }
        if (o == opAdd || o == opSub || o == opMul)
            {
            if (d.ops().count() != (u32)2)
                return false;
            i64 ak = (i64)0; i64 al = (i64)0; i64 ah = (i64)0;
            i64 bk = (i64)0; i64 bl = (i64)0; i64 bh = (i64)0;
            if (!parRangeIndex(f, o0, iv, def, phiBlk, at, depth + (u32)1, &ak, &al, &ah)
                || !parRangeIndex(f, (IROperand*)d.ops().get((u32)1), iv, def, phiBlk, at, depth + (u32)1, &bk, &bl, &bh))
                return false;
            if (o == opAdd)
                {
                k[0] = ak + bk; lo[0] = al + bl; hi[0] = ah + bh;
                return true;
                }
            if (o == opSub)
                {
                k[0] = ak - bk; lo[0] = al - bh; hi[0] = ah - bl;
                return true;
                }
            // A product with a constant (one side a single value, no i),
            // none of it overflowing.
            i64 m = (i64)0;
            if (bk == (i64)0 && bl == bh && Lower.parMulOk(bl, ak) && Lower.parMulOk(bl, al) && Lower.parMulOk(bl, ah))
                { m = bl; k[0] = ak * m; lo[0] = al * m; hi[0] = ah * m; }
            else if (ak == (i64)0 && al == ah && Lower.parMulOk(al, bk) && Lower.parMulOk(al, bl) && Lower.parMulOk(al, bh))
                { m = al; k[0] = bk * m; lo[0] = bl * m; hi[0] = bh * m; }
            else
                return false;
            if (m < (i64)0)
                {
                i64 t = lo[0]; lo[0] = hi[0]; hi[0] = t;
                }
            return true;
            }
        // A multiply by a power of two, as the optimiser leaves it.
        if (o == opShl)
            {
            i64 n = (i64)0 - (i64)1;
            if (d.ops().count() != (u32)2 || !parImmOf((IROperand*)d.ops().get((u32)1), def, &n) || n < (i64)0 || n > (i64)30)
                return false;
            if (!parRangeIndex(f, o0, iv, def, phiBlk, at, depth + (u32)1, k, lo, hi))
                return false;
            i64 m = (i64)1 << n;
            if (!Lower.parMulOk(k[0], m) || !Lower.parMulOk(lo[0], m) || !Lower.parMulOk(hi[0], m))
                return false;
            k[0] = k[0] * m;
            lo[0] = lo[0] * m;
            hi[0] = hi[0] * m;
            return true;
            }
        if (o == opPhi)
            return d.ops().count() == (u32)4 && parPhiRange(f, d, def, phiBlk, at, lo, hi);
        return false;
        }

    // The values an inner counting loop's induction phi takes where block at
    // uses it, in [lo, hi]: from a constant, by a positive constant step,
    // while below a constant. Its header tests it (pv < bound, at reached
    // only on the true side) or, rotated, tests the next value at the bottom
    // of the one-block body (pv + c < bound, c no less than the step,
    // looping back to the phi's own block).
    final bool parPhiRange(IRFunc* f, IRInsn* phi, Map* def, Map* phiBlk, IRBlock* at, i64* lo, i64* hi)
        {
        IRValue* pv = phi.res();
        if (pv == (IRValue*)0)
            return false;
        IRBlock* H = (IRBlock*)phiBlk.get((Hashable*)String.withU32(pv.seq()));
        if (H == (IRBlock*)0)
            return false;
        i64 start = (i64)0;
        i64 step = (i64)0;
        bool haveStart = false;
        for (u32 e = (u32)0; e < (u32)2; e = e + (u32)1)
            {
            IROperand* ev = (IROperand*)phi.ops().get(e * (u32)2 + (u32)1);
            i64 v = (i64)0;
            if (parImmOf(ev, def, &v))
                {
                start = v;
                haveStart = true;
                continue;
                }
            if (ev.kind() != (u8)OPK_USE || ev.val() == (IRValue*)0)
                return false;
            IRInsn* ed = (IRInsn*)def.get((Hashable*)String.withU32(ev.val().seq()));
            if (ed == (IRInsn*)0)
                return false;
            IROperand* a0 = ed.ops().count() == (u32)2 ? (IROperand*)ed.ops().get((u32)0) : (IROperand*)0;
            IROperand* a1 = ed.ops().count() == (u32)2 ? (IROperand*)ed.ops().get((u32)1) : (IROperand*)0;
            i64 sv = (i64)0;
            if (ed.isOp(opAdd) && a0 != (IROperand*)0 && a0.kind() == (u8)OPK_USE && a0.val() != (IRValue*)0 && a0.val().seq() == pv.seq()
                && parImmOf(a1, def, &sv) && sv > (i64)0 && step == (i64)0)
                {
                step = sv;
                continue;
                }
            return false;
            }
        if (!haveStart || step == (i64)0 || start < (i64)0)
            return false;
        IRInsn* t = H.term();
        if (t == (IRInsn*)0 || !t.isOp(opCondBranch) || t.ops().count() < (u32)3)
            return false;
        IROperand* c0 = (IROperand*)t.ops().get((u32)0);
        if (c0.kind() != (u8)OPK_USE || c0.val() == (IRValue*)0)
            return false;
        IRInsn* g = (IRInsn*)def.get((Hashable*)String.withU32(c0.val().seq()));
        if (g == (IRInsn*)0 || !g.isOp(opICmp) || g.ops().count() < (u32)2 || g.pred() == (String*)0)
            return false;
        IROperand* g0 = (IROperand*)g.ops().get((u32)0);
        IROperand* t1 = (IROperand*)t.ops().get((u32)1);
        if (g0.kind() != (u8)OPK_USE || g0.val() == (IRValue*)0 || t1.kind() != (u8)OPK_BLOCK || t1.blk() == (IRBlock*)0)
            return false;
        bool rotated = false;
        if (g0.val().seq() != pv.seq())
            {
            IRInsn* nd = (IRInsn*)def.get((Hashable*)String.withU32(g0.val().seq()));
            i64 c = (i64)0;
            if (nd == (IRInsn*)0 || !nd.isOp(opAdd) || nd.ops().count() != (u32)2
                || ((IROperand*)nd.ops().get((u32)0)).kind() != (u8)OPK_USE || ((IROperand*)nd.ops().get((u32)0)).val() == (IRValue*)0
                || ((IROperand*)nd.ops().get((u32)0)).val().seq() != pv.seq()
                || !parImmOf((IROperand*)nd.ops().get((u32)1), def, &c) || c < step || t1.blk() != H)
                return false;
            rotated = true;
            }
        else if (!parOnlyThrough(f, t1.blk(), H, at))
            return false;
        i64 bound = (i64)0;
        if (!parImmOf((IROperand*)g.ops().get((u32)1), def, &bound))
            return false;
        String* pr = g.pred();
        bool lt = pr.equals(String.withCString("SLT")) || pr.equals(String.withCString("ULT"));
        bool le = pr.equals(String.withCString("SLE")) || pr.equals(String.withCString("ULE"));
        if (!lt && !le)
            return false;
        lo[0] = start;
        hi[0] = le ? bound : bound - (i64)1;
        // A rotated loop runs its body once before its first test.
        if (rotated && hi[0] < start)
            hi[0] = start;
        return hi[0] >= lo[0];
        }

    // Arithmetic / compare / convert, the ops that count as per-item compute
    // for the cost model (not loads, stores, address maths, phis or branches).
    final bool parIsComputeOp(u16 op)
        {
        return op == opAdd || op == opSub
            || op == opMul || op == opUDiv
            || op == opSDiv || op == opURem
            || op == opSRem || op == opShl
            || op == opLShr || op == opAShr
            || op == opAnd || op == opOr
            || op == opXor || op == opNeg
            || op == opNot || op == opFAdd
            || op == opFSub || op == opFMul
            || op == opFDiv || op == opFNeg
            || op == opFSqrt || op == opICmp
            || op == opFCmp || op == opSelect
            || op == opSIToFp || op == opUIToFp
            || op == opFpToSI || op == opFpToUI
            || op == opFpExt || op == opFpTrunc;
        }
    // The block's per-item cost, for par-auto's static classifier
    // (par-auto-parallelisation.md): `ops=<n>` the compute-op count, and `loop`
    // when the body has an inner loop (a branch back to an earlier block). The
    // runtime already has bytes-per-item from the footprints, so intensity is
    // ops/byte; a `loop` makes the item compute-heavy whatever the straight-line
    // count (its trips are data-dependent), so the runtime does not prune the
    // GPU for it. Both compilers emit this identically (same IR).
    // The cost of f and of every function of the program it calls, once
    // each (a kernel inlines its helpers, so their work is the item's work):
    // ops summed, and `loop` when f has a nested loop (its outer parallel
    // loop is one back edge, so a second is a nested one) or any helper has
    // a loop at all. Intrinsics and runtime calls add nothing. As the
    // reference (costOf:).
    final void parCostOf(IRFunc* f, Map* visited, i64* ops, bool* loop, bool top)
        {
        visited.set((Hashable*)f.name(), (Object*)f.name());
        i64 backEdges = (i64)0;
        // Each block's index, so a branch's target is found without a scan
        // of the blocks (checked before it is trusted, as Arm64 does). A
        // block listed twice counts at each place, so then the scan stays.
        bool twice = false;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bk = (IRBlock*)f.blocks().get(b);
            u32 was = bk.bix();
            if (was < b && (IRBlock*)f.blocks().get(was) == bk)
                twice = true;
            bk.setBix(b);
            }
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ins = (IRInsn*)bb.insns().get(i);
                if (parIsComputeOp(ins.opc()))
                    *ops = *ops + (i64)1;
                if ((ins.isOp(opCall) || ins.isOp(opCallBanked)
                     || ins.isOp(opCallCloaked))
                    && ins.ops().count() > (u32)0 && ((IROperand*)ins.ops().get((u32)0)).kind() == (u8)OPK_SYM)
                    {
                    String* callee = ((IROperand*)ins.ops().get((u32)0)).name();
                    // The last function of that name, as a scan of them all
                    // found it (once per call, which made a large program's
                    // blocks take hours).
                    Array* gs = (Array*)parFuncsNamed().get((Hashable*)callee);
                    IRFunc* target = gs != (Array*)0 && gs.count() > (u32)0 ? (IRFunc*)gs.get(gs.count() - (u32)1) : (IRFunc*)0;
                    // A small float's conversion counts as the call alone (the
                    // reference explains).
                    if (target != (IRFunc*)0 && visited.get((Hashable*)callee) == (Object*)0
                        && !callee.hasPrefix(String.withCString("_xt_fpk_")))
                        parCostOf(target, visited, ops, loop, false);
                    }
                }
            IRInsn* t = bb.term();
            if (t != (IRInsn*)0)
                for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)t.ops().get(k);
                    if (o.kind() != (u8)OPK_BLOCK)
                        continue;
                    u32 j = o.blk() != (IRBlock*)0 ? o.blk().bix() : (u32)$FFFFFFFF;
                    if (!twice && j < f.blocks().count() && (IRBlock*)f.blocks().get(j) == o.blk())
                        {
                        if (j <= b)
                            backEdges = backEdges + (i64)1;
                        }
                    else
                        for (j = (u32)0; j < f.blocks().count(); j = j + (u32)1)
                            if ((IRBlock*)f.blocks().get(j) == o.blk() && j <= b)
                                backEdges = backEdges + (i64)1;
                    }
            }
        if (backEdges >= (top ? (i64)2 : (i64)1))
            *loop = true;
        }

    // ` merge=<n>,…` (or nothing; n counts the red= words from 0): the
    // reductions a node may fold before
    // the coordinator does — integer + * & | ^, min and max always; float +
    // and * only under :goal(speed); float min and max always. In field
    // order. As the reference's mergeWordsIn.
    final String* parMergeWords(IRFunc* f)
        {
        String* w = String.withCString("");
        if (_mRedOps == (Map*)0 || f.params().count() == (u32)0)
            return w;
        IRLayout* lay = self.mslLayoutOf(mslPointee(((IRValue*)f.params().get((u32)0)).ty()));
        if (lay == (IRLayout*)0)
            return w;
        bool first = true;
        u32 ord = (u32)0;
        for (u32 k = (u32)0; k < lay.fieldCount(); k = k + (u32)1)
            {
            String* op = (String*)_mRedOps.get((Hashable*)String.withU32(k));
            if (op == (String*)0)
                continue;
            u32 at = ord;
            ord = ord + (u32)1;
            String* t = lay.typeAt(k);
            bool isFloat = t != (String*)0 && (IRType.is(t, tyF32) || IRType.is(t, tyF64));
            bool m = op.equals(String.withCString("min")) || op.equals(String.withCString("max"));
            bool arith = op.equals(String.withCString("+")) || op.equals(String.withCString("*"));
            if (!isFloat)
                m = m || arith || op.equals(String.withCString("&")) || op.equals(String.withCString("|"))
                    || op.equals(String.withCString("^"));
            else if (_mFast)
                m = m || arith;
            if (!m)
                continue;
            w.appendCString(first ? " merge=" : ",");
            w.append(String.withU32(at));
            first = false;
            }
        return w;
        }

    final String* parCostWords(IRFunc* f)
        {
        i64 ops = (i64)0;
        bool loop = false;
        parCostOf(f, new Map(), &ops, &loop, true);
        String* w = new String();
        w.appendCString(" ops=");
        w.append(String.withI64(ops));
        if (loop)
            w.appendCString(" loop");
        return w;
        }

    // §4: a read of a buffer the block also writes must be at the element
    // this work item writes. `b[i] = b[i - 1] + …` reads another item's
    // result: that is a scan, not a par. Returns the complaint, or 0.
    // Whether f checks a subscript: it names a check site, the string a
    // checked build's subscript check reports (Lower.isCheckSite).
    final bool parChecksSubscripts(IRFunc* f)
        {
        Map* lits = new Map();
        for (u32 j = (u32)0; j < _m.syms().count(); j = j + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)_m.syms().get(j);
            if (sym.kind() == (u8)SYM_STRINGLIT && sym.bytes() != (Array*)0 && Lower.isCheckSite(sym.bytes()))
                lits.set((Hashable*)sym.name(), (Object*)sym);
            }
        if (lits.count() == (u32)0)
            return false;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                for (u32 q = (u32)0; q < ip.ops().count(); q = q + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(q);
                    if (o.kind() == (u8)OPK_SYM && lits.get((Hashable*)o.name()) != (Object*)0)
                        return true;
                    }
                }
            }
        return false;
        }

    // Rows (#16): whether op indexes K * i + j, i the item and j an inner
    // loop's counter that stays in [0, K) wherever block at uses it, so that
    // each item touches only its own row of K elements. The row length K
    // (above 0), else 0. *needHi is 0 when that holds for any run, else the
    // most items a run may end at (hi, guardhi=): with j below i, the row
    // holds j only while i is at most K. As the reference's rowStripe.
    final i64 parRowStripe(IRFunc* f, IROperand* op, IRValue* iv, Map* def, Map* phiBlk, IRBlock* at, i64* needHi)
        {
        needHi[0] = (i64)0;
        IRInsn* d = parStripExt(op, def);
        if (d == (IRInsn*)0 || !d.isOp(opAdd) || d.ops().count() != (u32)2)
            return (i64)0;
        for (u32 s = (u32)0; s < (u32)2; s = s + (u32)1)
            {
            ParIdx* b = parIndex((IROperand*)d.ops().get(s), iv, def, (u32)0);
            if (!b.affine || b.k <= (i64)0 || b.c != (i64)0)
                continue;
            i64 hiMax = parRowCounter(f, (IROperand*)d.ops().get((u32)1 - s), iv, def, phiBlk, at, b.k);
            if (hiMax < (i64)0)
                continue;
            needHi[0] = hiMax;
            return b.k;
            }
        return (i64)0;
        }

    // Whether op is an inner loop's counter that is in [0, K) wherever block
    // at uses it: a phi of its loop's header, from a constant no less than 0,
    // stepped by a positive constant, the header's test `phi < B` (unsigned
    // or signed) with B a constant no more than K, or the item i itself. And
    // at is reached only through that test's true edge: the body's one way
    // in, at is not reached without it, and not again from the loop's exit
    // without it. -1 when not; 0 for a constant B; K + 1 for B the item, the
    // most a run's end may be.
    final i64 parRowCounter(IRFunc* f, IROperand* op, IRValue* iv, Map* def, Map* phiBlk, IRBlock* at, i64 K)
        {
        IRInsn* ph = parStripExt(op, def);
        if (ph == (IRInsn*)0 || !ph.isOp(opPhi) || ph.ops().count() != (u32)4 || ph.res() == (IRValue*)0 || ph.res() == iv)
            return (i64)-1;
        IRValue* pv = ph.res();
        IRBlock* H = (IRBlock*)phiBlk.get((Hashable*)String.withU32(pv.seq()));
        if (H == (IRBlock*)0)
            return (i64)-1;
        bool started = false;
        bool stepped = false;
        for (u32 e = (u32)0; e < (u32)2; e = e + (u32)1)
            {
            IROperand* ev = (IROperand*)ph.ops().get(e * (u32)2 + (u32)1);
            i64 sv = (i64)0;
            if (parImmOf(ev, def, &sv))
                {
                if (sv < (i64)0)
                    return (i64)-1;
                started = true;
                continue;
                }
            IRInsn* ed = parStripExt(ev, def);
            if (ed != (IRInsn*)0 && ed.isOp(opConst) && ((IROperand*)ed.ops().get((u32)0)).kind() == (u8)OPK_IMMI)
                {
                if (((IROperand*)ed.ops().get((u32)0)).imm() < (i64)0)
                    return (i64)-1;
                started = true;
                continue;
                }
            i64 st = (i64)0;
            if (ed != (IRInsn*)0 && ed.isOp(opAdd) && ed.ops().count() == (u32)2
                && ((IROperand*)ed.ops().get((u32)0)).kind() == (u8)OPK_USE && ((IROperand*)ed.ops().get((u32)0)).val() == pv
                && parImmExt((IROperand*)ed.ops().get((u32)1), def, &st) && st > (i64)0)
                {
                stepped = true;
                continue;
                }
            return (i64)-1;
            }
        if (!started || !stepped)
            return (i64)-1;
        IRInsn* t = H.term();
        if (t == (IRInsn*)0 || !t.isOp(opCondBranch) || t.ops().count() < (u32)3)
            return (i64)-1;
        IROperand* c0 = (IROperand*)t.ops().get((u32)0);
        IROperand* tOp = (IROperand*)t.ops().get((u32)1);
        IROperand* fOp = (IROperand*)t.ops().get((u32)2);
        if (c0.kind() != (u8)OPK_USE || tOp.kind() != (u8)OPK_BLOCK || fOp.kind() != (u8)OPK_BLOCK)
            return (i64)-1;
        IRInsn* g = (IRInsn*)def.get((Hashable*)String.withU32(c0.val().seq()));
        if (g == (IRInsn*)0 || !g.isOp(opICmp) || g.ops().count() < (u32)2 || g.pred() == (String*)0)
            return (i64)-1;
        if (!(g.pred().equals(String.withCString("ULT")) || g.pred().equals(String.withCString("SLT"))))
            return (i64)-1;
        IROperand* g0 = (IROperand*)g.ops().get((u32)0);
        if (g0.kind() != (u8)OPK_USE || g0.val() != pv)
            return (i64)-1;
        IROperand* bo = (IROperand*)g.ops().get((u32)1);
        i64 res = (i64)-1;
        i64 bc = (i64)0;
        if (parImmOf(bo, def, &bc))
            {
            if (bc > K)
                return (i64)-1;
            res = (i64)0;
            }
        else if (bo.kind() == (u8)OPK_USE && bo.val() == iv)
            res = K + (i64)1;
        else
            {
            IRInsn* bd = parStripExt(bo, def);
            if (bd != (IRInsn*)0 && bd.isOp(opConst) && ((IROperand*)bd.ops().get((u32)0)).kind() == (u8)OPK_IMMI)
                {
                if (((IROperand*)bd.ops().get((u32)0)).imm() > K)
                    return (i64)-1;
                res = (i64)0;
                }
            else if (parIsValue(bo, iv, def))
                res = K + (i64)1;
            else
                return (i64)-1;
            }
        IRBlock* T = tOp.blk();
        IRBlock* F = fOp.blk();
        if (T == H || F == T)
            return (i64)-1;
        // The body's one way in is the true edge.
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            if (bb != H && parBranchesTo(bb, T))
                return (i64)-1;
            }
        if (parReachesAvoiding(f, (IRBlock*)f.blocks().get((u32)0), T, at)
            || parReachesAvoiding(f, F, T, at))
            return (i64)-1;
        return res;
        }

    // A constant, through width changes (xc writes 1 as a byte, widened).
    final bool parImmExt(IROperand* op, Map* def, i64* v)
        {
        if (parImmOf(op, def, v))
            return true;
        IRInsn* d = parStripExt(op, def);
        if (d == (IRInsn*)0 || !d.isOp(opConst) || d.ops().count() == (u32)0 || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_IMMI)
            return false;
        v[0] = ((IROperand*)d.ops().get((u32)0)).imm();
        return true;
        }

    // Whether op is v, through width changes and copies.
    final bool parIsValue(IROperand* op, IRValue* v, Map* def)
        {
        IROperand* o = op;
        for (u32 g = (u32)0; g < (u32)4; g = g + (u32)1)
            {
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                return false;
            if (o.val() == v)
                return true;
            IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(o.val().seq()));
            if (d == (IRInsn*)0 || !(d.isOp(opZExt) || d.isOp(opSExt) || d.isOp(opCopy)) || d.ops().count() == (u32)0)
                return false;
            o = (IROperand*)d.ops().get((u32)0);
            }
        return false;
        }

    // Whether block b's terminator can go to t.
    final bool parBranchesTo(IRBlock* b, IRBlock* t)
        {
        IRInsn* tm = b.term();
        if (tm == (IRInsn*)0)
            return false;
        for (u32 i = (u32)0; i < tm.ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)tm.ops().get(i);
            if (o.kind() == (u8)OPK_BLOCK && o.blk() == t)
                return true;
            }
        return false;
        }

    // Whether target is reached from start by a path that does not enter
    // avoid (start itself counts; a start that is avoid reaches nothing).
    final bool parReachesAvoiding(IRFunc* f, IRBlock* start, IRBlock* avoid, IRBlock* target)
        {
        if (start == avoid || target == avoid)
            return false;
        Set* seen = new Set();
        Array* work = new Array();
        seen.add((Hashable*)start.name());
        work.add((Object*)start);
        for (u32 w = (u32)0; w < work.count(); w = w + (u32)1)
            {
            IRBlock* b = (IRBlock*)work.get(w);
            if (b == target)
                return true;
            IRInsn* tm = b.term();
            if (tm == (IRInsn*)0)
                continue;
            for (u32 i = (u32)0; i < tm.ops().count(); i = i + (u32)1)
                {
                IROperand* o = (IROperand*)tm.ops().get(i);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == avoid || seen.contains((Hashable*)o.blk().name()))
                    continue;
                seen.add((Hashable*)o.blk().name());
                work.add((Object*)o.blk());
                }
            }
        return false;
        }

    // ── #16 step 2: a row block's kernel over its rows' elements ─────────
    // g, the kernel copy of a block whose rows are K long (parRowBuffers),
    // made to walk the elements instead of the rows: the counter then runs
    // over [lo * K, hi * K) (the runtime's span for an xgrid= kernel), item
    // i = counter / K and element j = counter % K, and the inner loop runs
    // its body once, for j, when j is below its bound. Only when the item is
    // the inner loop alone: the outer header's one phi is the counter, the
    // inner header's one phi is j (from 0, stepped by 1, tested j < B on its
    // true edge, its exit without phis), and nothing outside the inner loop
    // writes memory. False, and g untouched, otherwise. As the reference's
    // gridRewrite.
    final bool parGridRewrite(IRFunc* g, i64 K)
        {
        if (K <= (i64)0 || g.blocks().count() == (u32)0)
            return false;
        Map* def = new Map();
        Map* blkOf = new Map();
        IRInsn* ivPhi = (IRInsn*)0;
        IRBlock* H = (IRBlock*)0;
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ph = (IRInsn*)bb.phis().get(i);
                if (ph.res() == (IRValue*)0) continue;
                def.set((Hashable*)String.withU32(ph.res().seq()), (Object*)ph);
                blkOf.set((Hashable*)String.withU32(ph.res().seq()), (Object*)bb);
                if (ivPhi == (IRInsn*)0) { ivPhi = ph; H = bb; }
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() == (IRValue*)0) continue;
                def.set((Hashable*)String.withU32(ip.res().seq()), (Object*)ip);
                blkOf.set((Hashable*)String.withU32(ip.res().seq()), (Object*)bb);
                }
            }
        if (ivPhi == (IRInsn*)0 || H.phis().count() != (u32)1 || ivPhi.ops().count() != (u32)4)
            return false;
        IRValue* iv = ivPhi.res();
        // The counter's back edge: iv + 1 from the outer latch.
        IRBlock* latchO = (IRBlock*)0;
        IRInsn* ivInc = (IRInsn*)0;
        for (u32 e = (u32)0; e < (u32)2; e = e + (u32)1)
            {
            IROperand* bo = (IROperand*)ivPhi.ops().get(e * (u32)2);
            IROperand* vo = (IROperand*)ivPhi.ops().get(e * (u32)2 + (u32)1);
            IRInsn* d = vo.kind() == (u8)OPK_USE ? (IRInsn*)def.get((Hashable*)String.withU32(vo.val().seq())) : (IRInsn*)0;
            if (d != (IRInsn*)0 && parGridStep(d, iv, def))
                {
                latchO = bo.blk();
                ivInc = d;
                }
            }
        if (latchO == (IRBlock*)0 || H.term() == (IRInsn*)0 || !H.term().isOp(opCondBranch) || H.term().ops().count() != (u32)3)
            return false;
        IRBlock* T = ((IROperand*)H.term().ops().get((u32)1)).blk();
        IROperand* hc = (IROperand*)H.term().ops().get((u32)0);
        IRInsn* hCmp = hc.kind() == (u8)OPK_USE ? (IRInsn*)def.get((Hashable*)String.withU32(hc.val().seq())) : (IRInsn*)0;
        Set* outer = parGridLoop(g, H, latchO);
        if (outer == (Set*)0 || T == (IRBlock*)0 || !outer.contains((Hashable*)T.name()))
            return false;
        // The inner loop: a header in the outer loop with one phi j, from 0
        // stepped by 1, whose loop holds every other block of the outer loop
        // that has phis (loops and joins inside an element are the
        // element's own).
        IRBlock* H2 = (IRBlock*)0;
        IRInsn* jPhi = (IRInsn*)0;
        IRBlock* latch2 = (IRBlock*)0;
        Set* inner = (Set*)0;
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* cb = (IRBlock*)g.blocks().get(b);
            if (cb == H || cb.phis().count() != (u32)1 || !outer.contains((Hashable*)cb.name()))
                continue;
            IRInsn* cp = (IRInsn*)cb.phis().get((u32)0);
            if (cp.ops().count() != (u32)4 || cp.res() == (IRValue*)0)
                continue;
            IRBlock* cl2 = (IRBlock*)0;
            bool zero = false;
            for (u32 e = (u32)0; e < (u32)2; e = e + (u32)1)
                {
                IROperand* bo = (IROperand*)cp.ops().get(e * (u32)2);
                IROperand* vo = (IROperand*)cp.ops().get(e * (u32)2 + (u32)1);
                i64 cv = (i64)-1;
                if (parGridConst(vo, def, &cv) && cv == (i64)0)
                    zero = true;
                else
                    {
                    IRInsn* d = vo.kind() == (u8)OPK_USE ? (IRInsn*)def.get((Hashable*)String.withU32(vo.val().seq())) : (IRInsn*)0;
                    if (d != (IRInsn*)0 && parGridStep(d, cp.res(), def))
                        cl2 = bo.blk();
                    }
                }
            if (!zero || cl2 == (IRBlock*)0)
                continue;
            Set* lp = parGridLoop(g, cb, cl2);
            bool holds = true;
            for (u32 q = (u32)0; q < g.blocks().count() && holds; q = q + (u32)1)
                {
                IRBlock* ob = (IRBlock*)g.blocks().get(q);
                if (ob != H && ob != cb && ob.phis().count() > (u32)0 && outer.contains((Hashable*)ob.name())
                    && !lp.contains((Hashable*)ob.name()))
                    holds = false;
                }
            if (!holds)
                continue;
            if (H2 != (IRBlock*)0)
                return false;
            H2 = cb;
            jPhi = cp;
            latch2 = cl2;
            inner = lp;
            }
        if (H2 == (IRBlock*)0 || H2.term() == (IRInsn*)0 || !H2.term().isOp(opCondBranch) || H2.term().ops().count() != (u32)3)
            return false;
        IRValue* jv = jPhi.res();
        IRBlock* body2 = ((IROperand*)H2.term().ops().get((u32)1)).blk();
        IRBlock* exit2 = ((IROperand*)H2.term().ops().get((u32)2)).blk();
        if (body2 == (IRBlock*)0 || exit2 == (IRBlock*)0 || !inner.contains((Hashable*)body2.name())
            || inner.contains((Hashable*)exit2.name()) || exit2.phis().count() != (u32)0)
            return false;
        // The test: j < B, j on the left.
        IROperand* c2 = (IROperand*)H2.term().ops().get((u32)0);
        IRInsn* cmp2 = c2.kind() == (u8)OPK_USE ? (IRInsn*)def.get((Hashable*)String.withU32(c2.val().seq())) : (IRInsn*)0;
        if (cmp2 == (IRInsn*)0 || !cmp2.isOp(opICmp) || cmp2.pred() == (String*)0 || cmp2.ops().count() != (u32)2
            || (!cmp2.pred().equals(String.withCString("ULT")) && !cmp2.pred().equals(String.withCString("SLT"))))
            return false;
        IROperand* cl = (IROperand*)cmp2.ops().get((u32)0);
        // The counter walks [lo * K, hi * K): it must hold that. With j < i
        // the run ends by K + 1 (guardhi=), so (K + 1) * K; with a constant
        // bound the rows are any number, so only a 64-bit counter.
        IROperand* cb2 = (IROperand*)cmp2.ops().get((u32)1);
        bool tri = cb2.kind() == (u8)OPK_USE && cb2.val() == iv;
        bool wide = IRType.is(iv.ty(), tyI64) || IRType.is(iv.ty(), tyU64);
        bool signedCtr = IRType.is(iv.ty(), tyI32);
        if (!wide && !(tri && (K + (i64)1) * K < (signedCtr ? (i64)2147483647 : (i64)4294967295)))
            return false;
        if (cl.kind() != (u8)OPK_USE || cl.val() != jv)
            return false;
        // Nothing outside the inner loop writes memory (it would run K times).
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            if (!outer.contains((Hashable*)bb.name()) || inner.contains((Hashable*)bb.name()))
                continue;
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                if (((IRInsn*)bb.insns().get(i)).opHas((u32)OPF_WRITES))
                    return false;
            }
        // The rewrite. i and j at the outer body's top.
        String* ty = iv.ty();
        IRInsn* kc = IRInsn.with(String.withCString("Const"));
        kc.setRes(new IRValue(ty));
        kc.add(IROperand.immI(K, ty));
        IRInsn* di = IRInsn.with(String.withCString("UDiv"));
        di.setRes(new IRValue(ty));
        di.add(IROperand.useVal(iv));
        di.add(IROperand.useVal(kc.res()));
        // The remainder in the counter's type (converted to j's below).
        IRInsn* rj = IRInsn.with(String.withCString("URem"));
        rj.setRes(new IRValue(ty));
        rj.add(IROperand.useVal(iv));
        rj.add(IROperand.useVal(kc.res()));
        T.insns().insert((u32)0, (Object*)rj);
        T.insns().insert((u32)0, (Object*)di);
        T.insns().insert((u32)0, (Object*)kc);
        IRValue* jNew = rj.res();
        if (!jv.ty().equals(ty))
            {
            IRInsn* cv = IRInsn.with(String.withCString(gpuBytes(jv.ty()) < gpuBytes(ty) ? "Trunc" : "ZExt"));
            cv.setRes(new IRValue(String.withString(jv.ty())));
            cv.add(IROperand.useVal(rj.res()));
            T.insns().insert((u32)3, (Object*)cv);
            jNew = cv.res();
            }
        // The counter's uses inside the loop become i, but for its own step
        // and the outer test; j's become the remainder.
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            bool inLoop = outer.contains((Hashable*)bb.name()) && bb != H;
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip == di || ip == rj || ip == ivInc || ip == hCmp)
                    continue;
                if (inLoop)
                    parGridSubst(ip, iv, di.res());
                parGridSubst(ip, jv, jNew);
                }
            if (bb.term() != (IRInsn*)0)
                {
                if (inLoop)
                    parGridSubst(bb.term(), iv, di.res());
                parGridSubst(bb.term(), jv, jNew);
                }
            }
        // One trip of the inner loop: its latch goes to its exit, and j's phi
        // goes.
        IRInsn* lt = latch2.term();
        for (u32 k = (u32)0; lt != (IRInsn*)0 && k < lt.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)lt.ops().get(k);
            if (o.kind() == (u8)OPK_BLOCK && o.blk() == H2)
                lt.ops().set(k, (Object*)IROperand.block(exit2));
            }
        H2.phis().removeAt((u32)0);
        return true;
        }

    // d is v + 1.
    final bool parGridStep(IRInsn* d, IRValue* v, Map* def)
        {
        if (!d.isOp(opAdd) || d.ops().count() != (u32)2)
            return false;
        for (u32 s = (u32)0; s < (u32)2; s = s + (u32)1)
            {
            IROperand* a = (IROperand*)d.ops().get(s);
            i64 c = (i64)0;
            if (a.kind() == (u8)OPK_USE && a.val() == v && parGridConst((IROperand*)d.ops().get((u32)1 - s), def, &c) && c == (i64)1)
                return true;
            }
        return false;
        }

    // A constant, through widenings (the lowering's ZExt of a narrow literal).
    final bool parGridConst(IROperand* op, Map* def, i64* v)
        {
        IROperand* o = op;
        for (u32 g = (u32)0; g < (u32)4; g = g + (u32)1)
            {
            if (parImmOf(o, def, v))
                return true;
            if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                return false;
            IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(o.val().seq()));
            if (d == (IRInsn*)0 || !(d.isOp(opZExt) || d.isOp(opSExt)) || d.ops().count() != (u32)1)
                return false;
            o = (IROperand*)d.ops().get((u32)0);
            }
        return false;
        }

    // The natural loop of the back edge latch -> header: the blocks that
    // reach latch without passing header, and header. Names, or 0.
    final Set* parGridLoop(IRFunc* g, IRBlock* header, IRBlock* latch)
        {
        Map* preds = new Map();
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            IRInsn* t = bb.term();
            for (u32 k = (u32)0; t != (IRInsn*)0 && k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK || o.blk() == (IRBlock*)0)
                    continue;
                Array* ps = (Array*)preds.get((Hashable*)o.blk().name());
                if (ps == (Array*)0) { ps = new Array(); preds.set((Hashable*)o.blk().name(), (Object*)ps); }
                ps.add((Object*)bb);
                }
            }
        Set* members = new Set();
        members.add((Hashable*)header.name());
        Array* work = new Array();
        if (latch != header)
            {
            members.add((Hashable*)latch.name());
            work.add((Object*)latch);
            }
        while (work.count() > (u32)0)
            {
            IRBlock* bb = (IRBlock*)work.get(work.count() - (u32)1);
            work.removeLast();
            Array* ps = (Array*)preds.get((Hashable*)bb.name());
            for (u32 k = (u32)0; ps != (Array*)0 && k < ps.count(); k = k + (u32)1)
                {
                IRBlock* p = (IRBlock*)ps.get(k);
                if (members.contains((Hashable*)p.name()))
                    continue;
                members.add((Hashable*)p.name());
                work.add((Object*)p);
                }
            }
        return members;
        }

    // Each use of `from` among ip's operands becomes `to`.
    final void parGridSubst(IRInsn* ip, IRValue* from, IRValue* to)
        {
        for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)ip.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() == from)
                ip.ops().set(k, (Object*)IROperand.useVal(to));
            }
        }

    // ── #143 3f: an array reduction over 8- or 16-bit elements on a GPU ──
    // In g, the kernel copy of block cls, each array reduction whose elements
    // are 1 or 2 bytes works on a 32-bit copy of its array instead (the
    // runtime widens it on the way in and narrows it on the way out, told by
    // the header's arrw= word): the layout's field, the array's pointer and
    // its element addresses become 32-bit (I32 for signed elements, whose
    // min and max then compare signed); an update h[k] = h[k] op x has its
    // load and op made 32-bit and x widened; any other read of an element
    // is narrowed back for its uses; any other store widens its value. The
    // printers then see the 32-bit form they print. As the reference's
    // narrowArrays:.
    final void parNarrowArrays(IRFunc* g, IRModule* mod, String* cls)
        {
        parReadGridWords(cls.substringBytes((u32)8, cls.byteLength() - (u32)8));
        if (_mArrRed == (Map*)0 || _mArrRed.count() == (u32)0 || g.params().count() == (u32)0)
            return;
        IRValue* selfV = (IRValue*)g.params().get((u32)0);
        IRType* st = IRType.of(selfV.ty());
        if (st == (IRType*)0 || st.tag() != (u8)tyPtr || st.sub() == (String*)0)
            return;
        IRType* at = IRType.of(st.sub());
        if (at == (IRType*)0 || !IRType.isAgg(st.sub()) || at.aggId() >= mod.layouts().count())
            return;
        IRLayout* lay = (IRLayout*)mod.layouts().get(at.aggId());
        Array* keys = _mArrRed.allKeys();
        // In field order, so both compilers rewrite alike.
        Array* fields = new Array();
        for (u32 q = (u32)0; q < lay.fieldCount(); q = q + (u32)1)
            for (u32 r = (u32)0; r < keys.count(); r = r + (u32)1)
                if (((String*)keys.get(r)).equals(String.withU32(q)))
                    fields.add((Object*)Number.with(q));
        String* words = new String();
        for (u32 fi = (u32)0; fi < fields.count(); fi = fi + (u32)1)
            {
            u32 k = ((Number*)fields.get(fi)).asU32();
            String* fty = lay.typeAt(k);
            IRType* ft = IRType.of(fty);
            if (ft == (IRType*)0 || ft.tag() != (u8)tyPtr || ft.sub() == (String*)0)
                continue;
            String* T = ft.sub();
            u32 tb = IRType.bytes(T);
            bool sgn = IRType.is(T, tyI8) || IRType.is(T, tyI16);
            if ((tb != (u32)1 && tb != (u32)2) || !(sgn || IRType.is(T, tyU8) || IRType.is(T, tyU16)))
                continue;
            String* W = String.withCString(sgn ? "I32" : "U32");
            String* oldP = String.withFormat("Ptr(%s,", T.cString());
            String* newP = String.withFormat("Ptr(%s,", W.cString());
            String* ptrW = fty.replacing(oldP, newP);
            lay.setTypeAt(k, ptrW);
            parNarrowField(g, selfV, k, fty, ptrW, T, W, sgn);
            words.appendFormat("%s%u:%u:%s", words.byteLength() > (u32)0 ? "," : "", k, tb, sgn ? "s" : "u");
            }
        if (words.byteLength() > (u32)0)
            _parArrW.set((Hashable*)cls, (Object*)words);
        }

    // One field's rewrite in g (parNarrowArrays): fty its pointer type, ptrW
    // the 32-bit one, T the element and W its 32-bit type.
    final void parNarrowField(IRFunc* g, IRValue* selfV, u32 k, String* fty, String* ptrW, String* T, String* W, bool sgn)
        {
        Set* fas = new Set();      // seqs of FieldAddr(self, #k)
        Set* bps = new Set();      // seqs of the loaded pointers and element addresses
        Map* uses = new Map();     // seq -> use count
        Map* userOf = new Map();   // seq -> its last user
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            for (u32 i = (u32)0; i <= bb.phis().count() + bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = i < bb.phis().count() ? (IRInsn*)bb.phis().get(i)
                             : i < bb.phis().count() + bb.insns().count() ? (IRInsn*)bb.insns().get(i - bb.phis().count()) : bb.term();
                if (ip == (IRInsn*)0)
                    continue;
                for (u32 q = (u32)0; q < ip.ops().count(); q = q + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(q);
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                        continue;
                    Hashable* sk = (Hashable*)String.withU32(o.val().seq());
                    Number* c = (Number*)uses.get(sk);
                    uses.set(sk, (Object*)Number.with(c == (Number*)0 ? (u32)1 : c.asU32() + (u32)1));
                    userOf.set(sk, (Object*)ip);
                    }
                }
            }
        // The pointer: FieldAddr(self, #k), its Load, then every ElementAddr off
        // it (in block order: an address is defined before it is used).
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() == (IRValue*)0 || ip.ops().count() == (u32)0)
                    continue;
                IROperand* o0 = (IROperand*)ip.ops().get((u32)0);
                if (ip.isOp(opFieldAddr) && o0.kind() == (u8)OPK_USE && o0.val() == selfV && ip.ops().count() > (u32)1
                    && ((IROperand*)ip.ops().get((u32)1)).kind() == (u8)OPK_IMMI && ((IROperand*)ip.ops().get((u32)1)).imm() == (i64)k)
                    {
                    ip.res().setTy(ip.res().ty().replacing(fty, ptrW));
                    fas.add((Hashable*)String.withU32(ip.res().seq()));
                    }
                else if (ip.isOp(opLoad) && o0.kind() == (u8)OPK_USE && fas.contains((Hashable*)String.withU32(o0.val().seq())))
                    {
                    ip.res().setTy(ptrW);
                    bps.add((Hashable*)String.withU32(ip.res().seq()));
                    }
                else if (ip.isOp(opElementAddr) && o0.kind() == (u8)OPK_USE && bps.contains((Hashable*)String.withU32(o0.val().seq())))
                    {
                    ip.res().setTy(ptrW);
                    bps.add((Hashable*)String.withU32(ip.res().seq()));
                    }
                }
            }
        // The update ops: a load of an element whose one use is an op whose one
        // use is a store to an element.
        Set* upd = new Set();      // seqs of the loads and ops of updates
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ld = (IRInsn*)bb.insns().get(i);
                if (!ld.isOp(opLoad) || ld.res() == (IRValue*)0 || !parNarrowOn(ld, bps))
                    continue;
                Hashable* lk = (Hashable*)String.withU32(ld.res().seq());
                Number* lc = (Number*)uses.get(lk);
                IRInsn* op = (IRInsn*)userOf.get(lk);
                if (lc == (Number*)0 || lc.asU32() != (u32)1 || op == (IRInsn*)0 || op.res() == (IRValue*)0
                    || !(op.isOp(opAdd) || op.isOp(opOr) || op.isOp(opAnd) || op.isOp(opXor)) || !op.res().ty().equals(T))
                    continue;
                Hashable* ok = (Hashable*)String.withU32(op.res().seq());
                Number* oc = (Number*)uses.get(ok);
                IRInsn* stv = (IRInsn*)userOf.get(ok);
                if (oc == (Number*)0 || oc.asU32() != (u32)1 || stv == (IRInsn*)0 || !stv.isOp(opStore) || !parNarrowOn(stv, bps))
                    continue;
                upd.add(lk);
                upd.add(ok);
                }
            }
        // The rewrite, block by block.
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            Array* out = new Array();
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.isOp(opLoad) && ip.res() != (IRValue*)0 && parNarrowOn(ip, bps))
                    {
                    IRValue* old = ip.res();
                    if (upd.contains((Hashable*)String.withU32(old.seq())))
                        {
                        old.setTy(W);
                        out.add((Object*)ip);
                        continue;
                        }
                    // Read back narrowed: the load is 32-bit, a Trunc gives
                    // its users the element.
                    IRValue* wide = new IRValue(W);
                    ip.setRes(wide);
                    out.add((Object*)ip);
                    IRInsn* tr = IRInsn.with(String.withCString("Trunc"));
                    tr.copyDbg(ip);
                    tr.setRes(old);
                    tr.add(IROperand.useVal(wide));
                    out.add((Object*)tr);
                    continue;
                    }
                if (ip.res() != (IRValue*)0 && upd.contains((Hashable*)String.withU32(ip.res().seq())))
                    {
                    // The update's op: 32-bit, its other operand widened.
                    ip.res().setTy(W);
                    for (u32 q = (u32)0; q < ip.ops().count(); q = q + (u32)1)
                        {
                        IROperand* o = (IROperand*)ip.ops().get(q);
                        if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && upd.contains((Hashable*)String.withU32(o.val().seq())))
                            continue;
                        ip.ops().set(q, (Object*)parNarrowWiden(o, W, sgn, ip, out));
                        }
                    out.add((Object*)ip);
                    continue;
                    }
                if (ip.isOp(opStore) && parNarrowOn(ip, bps) && ip.ops().count() > (u32)1)
                    {
                    IROperand* v = (IROperand*)ip.ops().get((u32)1);
                    bool already = v.kind() == (u8)OPK_USE && v.val() != (IRValue*)0 && upd.contains((Hashable*)String.withU32(v.val().seq()));
                    if (!already)
                        ip.ops().set((u32)1, (Object*)parNarrowWiden(v, W, sgn, ip, out));
                    }
                out.add((Object*)ip);
                }
            bb.setInsns(out);
            }
        }

    // Whether ip's address (operand 0) is one of the array's (parNarrowField).
    final bool parNarrowOn(IRInsn* ip, Set* bps)
        {
        if (ip.ops().count() == (u32)0)
            return false;
        IROperand* a = (IROperand*)ip.ops().get((u32)0);
        return a.kind() == (u8)OPK_USE && a.val() != (IRValue*)0 && bps.contains((Hashable*)String.withU32(a.val().seq()));
        }

    // o as a W value: an immediate retyped, a value widened by an extension
    // added to out before `at`'s place (parNarrowField).
    final IROperand* parNarrowWiden(IROperand* o, String* W, bool sgn, IRInsn* at, Array* out)
        {
        if (o.kind() == (u8)OPK_IMMI)
            return IROperand.immI(o.imm(), W);
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0 || o.val().ty().equals(W))
            return o;
        IRInsn* x = IRInsn.with(String.withCString(sgn ? "SExt" : "ZExt"));
        x.copyDbg(at);
        x.setRes(new IRValue(W));
        x.add(o);
        out.add((Object*)x);
        return IROperand.useVal(x.res());
        }

    // The buffers of a one-dimensional block every access of which stays in
    // the item's own row (#16): K * i + j (parRowStripe), or K * i + c with c
    // in [0, K), with one K for the buffer. Buffer -> K. A row an inner
    // counter bounded by i holds needs the run to end by K + 1: a guardhi=
    // word, the smallest such, in the block's guard list (when it has one).
    // As the reference's rowBuffers.
    final Map* parRowBuffers(IRFunc* f, IRValue* iv, IRValue* selfVal, Array* ivars, Map* def, Set* arrBufs)
        {
        Map* rows = new Map();
        for (u32 j = (u32)0; j < ivars.count(); j = j + (u32)1)
            {
            String* n = (String*)ivars.get(j);
            if (n.equals(String.withCString("par$w")) || n.equals(String.withCString("par$d")))
                return rows;
            }
        Map* phiBlk = new Map();
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ph = (IRInsn*)bb.phis().get(i);
                if (ph.res() != (IRValue*)0)
                    phiBlk.set((Hashable*)String.withU32(ph.res().seq()), (Object*)bb);
                }
            }
        Map* kOf = new Map();       // buffer -> K, or 0 once any access is not a row's
        Map* hiOf = new Map();      // buffer -> the smallest run end its rows need
        bool anyStripe = false;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                u16 oc = ip.opc();
                if (!(oc == opStore || oc == opStoreVolatile || oc == opLoad || oc == opLoadVolatile) || ip.ops().count() == (u32)0)
                    continue;
                IROperand* a0 = (IROperand*)ip.ops().get((u32)0);
                if (a0.kind() != (u8)OPK_USE)
                    continue;
                IRInsn* ea = (IRInsn*)def.get((Hashable*)String.withU32(a0.val().seq()));
                if (ea == (IRInsn*)0 || !ea.isOp(opElementAddr) || ea.ops().count() < 2)
                    continue;
                String* buf = parBufferOf((IROperand*)ea.ops().get((u32)0), selfVal, ivars, def);
                if (buf == (String*)0 || arrBufs.contains((Hashable*)buf))
                    continue;
                Number* had = (Number*)kOf.get((Hashable*)buf);
                if (had != (Number*)0 && had.asI64() == (i64)0)
                    continue;
                i64 k = (i64)0;
                i64 hi = (i64)0;
                bool stripe = false;
                if (f4IndexOf(ea.res()) == (IRValue*)0)
                    {
                    IROperand* idx = (IROperand*)ea.ops().get((u32)1);
                    k = parRowStripe(f, idx, iv, def, phiBlk, bb, &hi);
                    stripe = k > (i64)0;
                    if (!stripe)
                        {
                        ParIdx* px = parIndex(idx, iv, def, (u32)0);
                        if (px.affine && px.k > (i64)0 && px.c >= (i64)0 && px.c < px.k)
                            k = px.k;
                        }
                    }
                if (k <= (i64)0 || (had != (Number*)0 && had.asI64() != k))
                    {
                    kOf.set((Hashable*)buf, (Object*)Number.withI64((i64)0));
                    continue;
                    }
                kOf.set((Hashable*)buf, (Object*)Number.withI64(k));
                if (stripe)
                    {
                    anyStripe = true;
                    hiOf.set((Hashable*)(String.withFormat("%s+", buf.cString())), (Object*)Number.with((u32)1));
                    }
                if (hi > (i64)0)
                    {
                    Number* h0 = (Number*)hiOf.get((Hashable*)buf);
                    if (h0 == (Number*)0 || hi < h0.asI64())
                        hiOf.set((Hashable*)buf, (Object*)Number.withI64(hi));
                    }
                }
            }
        if (!anyStripe)
            return rows;
        i64 runHi = (i64)0;
        Array* bufs = kOf.allKeys();
        for (u32 q = (u32)0; q < bufs.count(); q = q + (u32)1)
            {
            String* buf = (String*)bufs.get(q);
            i64 k = ((Number*)kOf.get((Hashable*)buf)).asI64();
            // Only a buffer with a row access proper: one written at K * i
            // + c alone is the plain affine case already.
            if (k <= (i64)0 || hiOf.get((Hashable*)(String.withFormat("%s+", buf.cString()))) == (Object*)0)
                continue;
            Number* h = (Number*)hiOf.get((Hashable*)buf);
            if (h != (Number*)0)
                {
                if (_parGuardList == (Array*)0)
                    continue;
                if (runHi == (i64)0 || h.asI64() < runHi)
                    runHi = h.asI64();
                }
            rows.set((Hashable*)buf, (Object*)Number.withI64(k));
            }
        if (runHi > (i64)0)
            {
            String* g = String.withFormat("r:%ld", runHi);
            bool have = false;
            for (u32 q = (u32)0; q < _parGuardList.count(); q = q + (u32)1)
                if (((String*)_parGuardList.get(q)).hasPrefix(String.withCString("r:")))
                    {
                    have = true;
                    _parGuardList.set(q, (Object*)g);
                    }
            if (!have)
                _parGuardList.add((Object*)g);
            }
        return rows;
        }

    final String* parDependence(IRFunc* f, Array* ivars)
        {
        _parF4Pair = (i32)-1;
        Map* def = new Map();
        IRValue* iv = (IRValue*)0;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ph = (IRInsn*)bb.phis().get(i);
                if (ph.res() == (IRValue*)0)
                    continue;
                def.set((Hashable*)String.withU32(ph.res().seq()), (Object*)ph);
                if (iv == (IRValue*)0)
                    iv = ph.res(); // the outer loop's counter: the first phi
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0)
                    def.set((Hashable*)String.withU32(ip.res().seq()), (Object*)ip);
                }
            }
        if (iv == (IRValue*)0 || f.params().count() == (u32)0)
            {
            // No induction variable to place its writes by (under -g the
            // loop's counter lives in a slot): a block writing an f4 array runs
            // on one thread (pairs=2), since its chunks could not be cut
            // safely.
            for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)f.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* ip = (IRInsn*)bb.insns().get(i);
                    if ((ip.opc() == opStore || ip.opc() == opStoreVolatile) && ip.ops().count() > (u32)0)
                        {
                        IROperand* a0 = (IROperand*)ip.ops().get((u32)0);
                        if (a0.kind() == (u8)OPK_USE && f4IndexOf(a0.val()) != (IRValue*)0)
                            _parF4Pair = (i32)2;
                        }
                    }
                }
            return (String*)0;
            }
        // The induction variable is the phi the loop's GUARD compares, not
        // simply the first phi: a reduction's accumulator is a phi too, and a
        // block with reductions lists one of those first (the reference's IR
        // does). An ICmp that takes a phi is the guard (or a min/max test, but
        // the guard comes first in block order); its phi operand is the iv.
        iv = parInductionVariable(f, def, iv);
        IRValue* selfVal = (IRValue*)f.params().get((u32)0);
        String* tensorWhy = parTensorDependence(f, iv, ivars, def);
        if (tensorWhy != (String*)0)
            return tensorWhy;
        // An array reduction's array: each chunk updates its own copy, so its
        // accesses meet no other item's (parReadGridWords read the fields).
        Set* arrBufs = new Set();
        for (u32 k = (u32)1; _mArrRed != (Map*)0 && k <= ivars.count(); k = k + (u32)1)
            if (_mArrRed.get((Hashable*)String.withU32(k)) != (Object*)0)
                arrBufs.add((Hashable*)ivars.get(k - (u32)1));
        Map* writes = new Map();        // buffer -> Array of "affine k c" strings
        Map* wShown = new Map();        // buffer -> its first write's index, as shown
        Map* wSym = new Map();          // buffer -> Array of its writes' symbolic forms (ParIdx)
        Array* reads = new Array();     // [buffer, form, shown]
        // f4 arrays: their elements are tested, not their bytes; a write the
        // chunks cannot keep apart (two to a byte) is a dependence.
        String* f4Why = (String*)0;
        Map* rowsOf = parRowBuffers(f, iv, selfVal, ivars, def, arrBufs);
        // One row length for every row buffer: the kernel may walk the rows'
        // elements instead (parGridRewrite, #16).
        Array* rk = rowsOf.allKeys();
        i64 oneK = (i64)0;
        for (u32 q = (u32)0; q < rk.count(); q = q + (u32)1)
            {
            i64 k = ((Number*)rowsOf.get((Hashable*)rk.get(q))).asI64();
            oneK = oneK == (i64)0 || oneK == k ? k : (i64)-1;
            }
        if (oneK > (i64)0 && f.name().byteLength() > (u32)4)
            _parRowsK.set((Hashable*)f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4), (Object*)Number.withI64(oneK));
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                u16 oc = ip.opc();
                bool isStore = oc == opStore || oc == opStoreVolatile;
                bool isLoad = oc == opLoad || oc == opLoadVolatile;
                // A call to an own-index writer (#1774), in a loop the compiler
                // lifted by itself: for each pointer argument it writes through
                // at the element its index argument names, a write and a read
                // of that element, checked as the block's own would be.
                Array* sum = (Array*)0;
                if (_parDepAuto && Lower.parCallsOut(oc))
                    {
                    sum = parOwnIdxCall(ip, f, selfVal, ivars, def, arrBufs, rowsOf);
                    if (sum == (Array*)0)
                        continue;
                    }
                else if ((!isStore && !isLoad) || ip.ops().count() == (u32)0)
                    continue;
                u32 nAcc = sum != (Array*)0 ? sum.count() : (u32)1;
                for (u32 ai = (u32)0; ai < nAcc; ai = ai + (u32)1)
                    {
                    IROperand* baseOp = (IROperand*)0;
                    IROperand* rawIdx = (IROperand*)0;
                    IRValue* eaRes = (IRValue*)0;
                    if (sum != (Array*)0)
                        {
                        // The pairs (p, k), flat: a write at an even ai, a read
                        // at the odd one after it.
                        u32 pk = ai - ai % (u32)2;
                        isStore = ai % (u32)2 == (u32)0;
                        baseOp = (IROperand*)ip.ops().get(((Number*)sum.get(pk)).asU32() + (u32)1);
                        rawIdx = (IROperand*)ip.ops().get(((Number*)sum.get(pk + (u32)1)).asU32() + (u32)1);
                        }
                    else
                        {
                        IROperand* a0 = (IROperand*)ip.ops().get((u32)0);
                        if (a0.kind() != (u8)OPK_USE)
                            continue;
                        IRInsn* ea = (IRInsn*)def.get((Hashable*)String.withU32(a0.val().seq()));
                        if (ea == (IRInsn*)0 || !ea.isOp(opElementAddr) || ea.ops().count() < 2)
                            continue;
                        baseOp = (IROperand*)ea.ops().get((u32)0);
                        rawIdx = (IROperand*)ea.ops().get((u32)1);
                        eaRes = ea.res();
                        }
                    String* buf = parDepBufferOf(baseOp, selfVal, ivars, def, (u32)0);
                    if (buf == (String*)0 || arrBufs.contains((Hashable*)buf))
                        continue;
                    IRValue* f4i = f4IndexOf(eaRes);
                    IROperand* idxOp = f4i != (IRValue*)0 ? IROperand.useVal(f4i) : rawIdx;
                    ParIdx* px = parIndex(idxOp, iv, def, (u32)0);
                    if (!px.affine)
                        px = parGridIndex(idxOp, iv, selfVal, ivars, def);
                    // A buffer every access of which stays in the item's row of K
                    // elements (#16): each access counts as the row's start.
                    Number* rowK = f4i == (IRValue*)0 ? (Number*)rowsOf.get((Hashable*)buf) : (Number*)0;
                    if (rowK != (Number*)0)
                        px = ParIdx.of(true, rowK.asI64(), (i64)0);
                    bool af = px.affine; i64 k = px.k; i64 c = px.c;
                    // An f4 write: two elements share each byte, so the chunks
                    // must start on one parity of k * i + c (k odd); one every item
                    // writes (k 0) or an index from data cannot be kept apart.
                    if (f4i != (IRValue*)0 && isStore && f4Why == (String*)0)
                        {
                        if (!af || k == (i64)0)
                            {
                            f4Why = String.withCString("writes the f4 array '");
                            f4Why.append(self.parShown(buf));
                            f4Why.appendCString("' at an index that is not k * i + c, so two work items could write the two halves of one byte");
                            }
                        else if (k % (i64)2 != (i64)0)
                            {
                            i32 pr = (i32)(((c % (i64)2) + (i64)2) % (i64)2);
                            if (_parF4Pair >= (i32)0 && _parF4Pair != pr)
                                f4Why = String.withCString("writes f4 arrays at offsets of both parities (as a[i] and a[i + 1]), so no split of its items keeps each byte on one thread");
                            _parF4Pair = pr;
                            }
                        }
                    ParIdx* sx = ParIdx.of(false, (i64)0, (i64)0);
                    if (_parGuardList != (Array*)0)
                        sx = af ? ParIdx.of(true, k, c) : parSymIndex(idxOp, iv, selfVal, def, (u32)0);
                    // …and in a grid, the point's flat index plus captured integers.
                    if (_parGuardList != (Array*)0 && !sx.affine)
                        sx = parGridSym(idxOp, iv, selfVal, ivars, def);
                    // A symbolic write with stride k != 0 is no scatter (as the reference).
                    bool symStrided = sx.affine && sx.k != (i64)0;
                    String* form = String.withCString(af ? "1 " : "0 ");
                    form.append(String.withI64(af ? k : (i64)0));
                    form.appendCString(" ");
                    form.append(String.withI64(af ? c : (i64)0));
                    String* shown = parShownIndex(af, k, c);
                    // §4: a write the shapes above do not cover (a scatter, or
                    // every item writing one element) is legal but unprovable: a
                    // warning, the first one per block.
                    if (isStore && _parScatter == (String*)0 && !symStrided && (!af || k == (i64)0))
                        {
                        String* sc = String.withCString("'");
                        sc.append(self.parShown(buf));
                        if (af)
                            {
                            sc.append(shown);
                            sc.appendCString("' from every work item");
                            }
                        else
                            sc.appendCString("' at an index computed from data");
                        _parScatter = sc;
                        }
                    if (isStore)
                        {
                        Array* ws = (Array*)writes.get((Hashable*)buf);
                        if (ws == (Array*)0)
                            {
                            ws = new Array();
                            writes.set((Hashable*)buf, (Object*)ws);
                            wShown.set((Hashable*)buf, (Object*)shown);
                            wSym.set((Hashable*)buf, (Object*)new Array());
                            }
                        ws.add((Object*)form);
                        ((Array*)wSym.get((Hashable*)buf)).add((Object*)sx);
                        }
                    else
                        {
                        Array* r = new Array();
                        r.add((Object*)buf);
                        r.add((Object*)form);
                        r.add((Object*)shown);
                        r.add((Object*)sx);
                        reads.add((Object*)r);
                        }
                    }
                }
            }
        if (f4Why != (String*)0)
            return f4Why;
        for (u32 i = (u32)0; i < reads.count(); i = i + (u32)1)
            {
            Array* r = (Array*)reads.get(i);
            String* buf = (String*)r.get((u32)0);
            String* form = (String*)r.get((u32)1);
            Array* ws = (Array*)writes.get((Hashable*)buf);
            if (ws == (Array*)0 || ws.count() == (u32)0)
                continue;
            bool dependent = false;
            Array* wsy = (Array*)wSym.get((Hashable*)buf);
            for (u32 j = (u32)0; j < ws.count(); j = j + (u32)1)
                {
                if (!Lower.parFormDep(form, (String*)ws.get(j)))
                    continue;
                // The same captured integers on both sides: they differ by a
                // constant, which the plain test settles. As the reference.
                ParIdx* rsy = (ParIdx*)r.get((u32)3);
                ParIdx* wsym = (ParIdx*)wsy.get(j);
                if (_parGuardList != (Array*)0 && rsy.affine && wsym.affine && ParIdx.sameTerms(rsy, wsym)
                    && !Lower.parAffineDep(rsy.k, rsy.c, wsym.k, wsym.c))
                    continue;
                String* g = _parGuardList != (Array*)0 ? Lower.parGuardFor((ParIdx*)r.get((u32)3), (ParIdx*)wsy.get(j)) : (String*)0;
                if (g == (String*)0 && _parGuardList != (Array*)0)
                    g = Lower.parIntervalGuardFor((ParIdx*)r.get((u32)3), (ParIdx*)wsy.get(j));
                if (g != (String*)0)
                    {
                    bool have = false;
                    for (u32 q = (u32)0; q < _parGuardList.count(); q = q + (u32)1)
                        if (((String*)_parGuardList.get(q)).equals(g))
                            have = true;
                    if (!have)
                        _parGuardList.add((Object*)g);
                    continue;
                    }
                dependent = true;
                }
            if (!dependent)
                continue;
            String* name = self.parShown(buf);
            String* out = String.withCString("reads ");
            out.append(name);
            out.append((String*)r.get((u32)2));
            out.appendCString(" while writing ");
            out.append(name);
            out.append((String*)wShown.get((Hashable*)buf));
            out.appendCString(", so an item would read another item's result; that is a scan, not a par");
            return out;
            }
        return (String*)0;
        }

    // The pairs (p, k), flat, by which the call `ci` writes and reads its
    // pointer argument p at the element its index argument k names (#1774),
    // when the callee is an own-index writer, of the program or of a
    // library, and each such argument is a buffer this check can place: the
    // buffer itself, of the callee's own pointer type. Else 0. A writer whose
    // buffer cannot be placed, or a function of the program that is no such
    // writer and is passed a buffer of numbers, makes the block a scatter, so
    // a lifted loop stays a loop.
    final Array* parOwnIdxCall(IRInsn* ci, IRFunc* f, IRValue* selfVal, Array* ivars, Map* def, Set* arrBufs, Map* rowsOf)
        {
        if ((!ci.isOp(opCall) && !ci.isOp(opCallBanked) && !ci.isOp(opCallCloaked)) || ci.ops().count() < (u32)2)
            return (Array*)0;
        IROperand* c = (IROperand*)ci.ops().get((u32)0);
        if (c.kind() != (u8)OPK_SYM)
            return (Array*)0;
        String* name = c.name();
        u32 nArgs = ci.ops().count() - (u32)2;   // less the callee and the memory
        IRFunc* g = (IRFunc*)_parFns.get((Hashable*)name);
        Array* sum = (Array*)0;
        if (g != (IRFunc*)0)
            sum = parOwnIdx(name);
        else if (_ownIdxImports != (Map*)0 && _ownIdxSums != (Map*)0 && _ownIdxImports.get((Hashable*)name) != (Object*)0)
            sum = (Array*)_ownIdxSums.get((Hashable*)name);
        if (sum == (Array*)0)
            {
            // A free function of the program that is no own-index writer,
            // passed a buffer of numbers, may write it from every item: the
            // parser lifted the loop on its own summary of the callee, which
            // this one does not confirm, or saw the buffer only through a
            // pointer the body declared (`u32* q = a; f(q, 0)`). The check
            // runtime (a checked build's _xt_check_bounds, passed the buffer
            // it checks) writes nothing the program reads.
            if (g == (IRFunc*)0 || g.blocks().count() == (u32)0 || name.indexOfByte('$') != String.notFound()
                || IRRuntime.isRuntime(name))
                return (Array*)0;
            for (u32 j = (u32)0; j < nArgs; j = j + (u32)1)
                {
                IROperand* o = (IROperand*)ci.ops().get(j + (u32)1);
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0 || !IRType.isPtr(o.val().ty()))
                    continue;
                IRType* pt = IRType.of(o.val().ty());
                if (pt == (IRType*)0 || pt.sub() == (String*)0 || (!IRType.isInt(pt.sub()) && !IRType.isFloat(pt.sub())))
                    continue;
                String* buf = parDepBufferOf(o, selfVal, ivars, def, (u32)0);
                if (buf == (String*)0)
                    continue;
                if (_parScatter == (String*)0)
                    {
                    String* sc = String.withCString("'");
                    sc.append(self.parShown(buf));
                    sc.appendCString("' through '");
                    sc.append(self.parShown(name));
                    sc.appendCString("'");
                    _parScatter = sc;
                    }
                return (Array*)0;
                }
            return (Array*)0;
            }
        String* bad = (String*)0;
        bool placed = true;
        for (u32 q = (u32)0; placed && q + (u32)1 < sum.count(); q = q + (u32)2)
            {
            u32 p = ((Number*)sum.get(q)).asU32();
            u32 k = ((Number*)sum.get(q + (u32)1)).asU32();
            if (p >= nArgs || k >= nArgs)
                {
                placed = false;
                continue;
                }
            IROperand* bo = (IROperand*)ci.ops().get(p + (u32)1);
            if (bo.kind() != (u8)OPK_USE || bo.val() == (IRValue*)0)
                {
                placed = false;
                continue;
                }
            // The buffer itself, not a cast of it: the callee's elements are
            // the buffer's.
            IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(bo.val().seq()));
            if (d != (IRInsn*)0 && d.isOp(opBitcast))
                placed = false;
            if (g != (IRFunc*)0 && (p >= g.params().count() || !((IRValue*)g.params().get(p)).ty().equals(bo.val().ty())))
                placed = false;
            String* buf = parDepBufferOf(bo, selfVal, ivars, def, (u32)0);
            if (buf == (String*)0)
                {
                placed = false;
                continue;
                }
            if (!placed || arrBufs.contains((Hashable*)buf) || rowsOf.get((Hashable*)buf) != (Object*)0 || parF4Buffer(f, buf, selfVal, ivars, def))
                {
                placed = false;
                bad = buf;
                }
            }
        if (placed)
            return sum;
        if (_parScatter == (String*)0)
            {
            String* sc = String.withCString("");
            if (bad != (String*)0)
                {
                sc.appendCString("'");
                sc.append(self.parShown(bad));
                sc.appendCString("' through '");
                }
            else
                sc.appendCString("through a pointer passed to '");
            sc.append(self.parShown(name));
            sc.appendCString("'");
            _parScatter = sc;
            }
        return (Array*)0;
        }

    // Whether f reaches the buffer named as an f4 array (two elements to a
    // byte), whose elements a callee's own-index summary does not describe.
    final bool parF4Buffer(IRFunc* f, String* buf, IRValue* selfVal, Array* ivars, Map* def)
        {
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (!ip.isOp(opElementAddr) || ip.ops().count() < (u32)2 || f4IndexOf(ip.res()) == (IRValue*)0)
                    continue;
                String* fb = parDepBufferOf((IROperand*)ip.ops().get((u32)0), selfVal, ivars, def, (u32)0);
                if (fb != (String*)0 && fb.equals(buf))
                    return true;
                }
            }
        return false;
        }

    // The own-index summary of the program's function named (#1774), as
    // parOwnIdxOf finds it, asked once; 0 for none.
    final Array* parOwnIdx(String* name)
        {
        if (_ownIdxMemo == (Map*)0)
            _ownIdxMemo = new Map();
        Array* had = (Array*)_ownIdxMemo.get((Hashable*)name);
        if (had == (Array*)0)
            {
            had = parOwnIdxOf(name);
            if (had == (Array*)0)
                had = new Array();
            _ownIdxMemo.set((Hashable*)name, (Object*)had);
            }
        return had.count() > (u32)0 ? had : (Array*)0;
        }

    // The pairs (p, k), flat and in order, for which the function named is an
    // own-index writer (#1774), or 0: every access through a pointer
    // parameter p is a read or write of p[k], k an integer parameter (through
    // a widening or a copy, and through the slots a -g build spills
    // parameters to: a local whose first access in the entry block stores
    // the parameter, and every store the parameter again); p goes nowhere
    // else (not stored, passed, compared or offset). Otherwise the function
    // is as libPureFn asks: no other memory touched, and no call but to a
    // pure function, a maths intrinsic or a trap. A pointer parameter on no
    // pair is not dereferenced at all. A cut (a Trunc) of k is no k: (u8)k
    // names the same element for k and k + 256.
    final Array* parOwnIdxOf(String* name)
        {
        IRFunc* g = (IRFunc*)_parFns.get((Hashable*)name);
        if (g == (IRFunc*)0 || g.blocks().count() == (u32)0 || g.params().count() < (u32)2)
            return (Array*)0;
        u32 np = g.params().count() - (u32)1;
        if (np > (u32)1000 || !((IRValue*)g.params().get(np)).ty().equals(String.withCString("Mem")))
            return (Array*)0;
        if (_ownIdxPure == (Map*)0)
            {
            _ownIdxPure = new Map();
            _ownIdxLits = new Map();
            for (u32 i = (u32)0; i < _m.syms().count(); i = i + (u32)1)
                {
                IRSymbol* s = (IRSymbol*)_m.syms().get(i);
                if (s.kind() == (u8)SYM_STRINGLIT)
                    _ownIdxLits.set((Hashable*)s.name(), (Object*)s);
                }
            }
        Map* pidx = new Map();
        for (u32 q = (u32)0; q < np; q = q + (u32)1)
            pidx.set((Hashable*)String.withU32(((IRValue*)g.params().get(q)).seq()), (Object*)Number.withU32(q));
        Map* def = new Map();
        Array* all = new Array();
        Array* terms = new Array();
        for (u32 b = (u32)0; b < g.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            all.addAll(bb.phis());
            all.addAll(bb.insns());
            if (bb.term() != (IRInsn*)0)
                terms.add((Object*)bb.term());
            }
        // Each value's uses: [instruction, operand index], flat.
        Map* uses = new Map();
        u32 nAll = all.count();
        all.addAll(terms);
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)all.get(i);
            if (n.res() != (IRValue*)0)
                def.set((Hashable*)String.withU32(n.res().seq()), (Object*)n);
            for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                    continue;
                String* key = String.withU32(o.val().seq());
                Array* us = (Array*)uses.get((Hashable*)key);
                if (us == (Array*)0)
                    {
                    us = new Array();
                    uses.set((Hashable*)key, (Object*)us);
                    }
                us.add((Object*)n);
                us.add((Object*)Number.withU32(k));
                }
            }
        // The locals whose address is taken (the -g slots): an address used
        // only to load or store through.
        Map* slots = new Map();   // slot -> its first access in the entry block is a store
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)all.get(i);
            if (!n.isOp(opAddrOf) || n.ops().count() == (u32)0 || ((IROperand*)n.ops().get((u32)0)).kind() != (u8)OPK_USE)
                continue;
            IRValue* sv = ((IROperand*)n.ops().get((u32)0)).val();
            if (sv == (IRValue*)0)
                return (Array*)0;
            String* skey = String.withU32(sv.seq());
            if (def.get((Hashable*)skey) != (Object*)0 || pidx.get((Hashable*)skey) != (Object*)0 || n.res() == (IRValue*)0)
                return (Array*)0;
            Array* us = (Array*)uses.get((Hashable*)String.withU32(n.res().seq()));
            for (u32 u = (u32)0; us != (Array*)0 && u < us.count(); u = u + (u32)2)
                {
                IRInsn* ui = (IRInsn*)us.get(u);
                bool mem = ui.isOp(opLoad) || ui.isOp(opLoadVolatile) || ui.isOp(opStore) || ui.isOp(opStoreVolatile);
                if (!mem || ((Number*)us.get(u + (u32)1)).asU32() != (u32)0)
                    return (Array*)0;
                }
            slots.set((Hashable*)skey, (Object*)skey);
            }
        // The slots that hold a parameter wherever they are read.
        Map* slotParam = new Map();
        IRBlock* entry = (IRBlock*)g.blocks().get((u32)0);
        Array* sk = slots.allKeys();
        for (u32 pass = (u32)0; pass < (u32)4; pass = pass + (u32)1)
            for (u32 s = (u32)0; s < sk.count(); s = s + (u32)1)
                {
                String* skey = (String*)sk.get(s);
                i64 held = (i64)-1;
                bool one = true;
                bool firstStore = false;
                bool seenEntry = false;
                for (u32 i = (u32)0; i < entry.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* n = (IRInsn*)entry.insns().get(i);
                    bool isSt = n.isOp(opStore) || n.isOp(opStoreVolatile);
                    if (!isSt && !n.isOp(opLoad) && !n.isOp(opLoadVolatile))
                        continue;
                    if (n.ops().count() == (u32)0 || !Lower.parSlotIs((IROperand*)n.ops().get((u32)0), skey, def))
                        continue;
                    firstStore = isSt;
                    seenEntry = true;
                    break;
                    }
                for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                    {
                    IRInsn* n = (IRInsn*)all.get(i);
                    if ((!n.isOp(opStore) && !n.isOp(opStoreVolatile)) || n.ops().count() < (u32)2
                        || !Lower.parSlotIs((IROperand*)n.ops().get((u32)0), skey, def))
                        continue;
                    i64 v = parParamOf((IROperand*)n.ops().get((u32)1), pidx, def, slotParam, (u32)0);
                    if (v < (i64)0 || (held >= (i64)0 && held != v))
                        one = false;
                    held = v;
                    }
                if (one && held >= (i64)0 && seenEntry && firstStore)
                    slotParam.set((Hashable*)skey, (Object*)Number.withI64(held));
                }
        // Every instruction, against the rules above.
        Map* eaOf = new Map();    // an own-index element's address -> p * 65536 + k
        Map* pairs = new Map();   // p * 65536 + k, as ten digits -> [p, k]
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            {
            bool term = i >= nAll;
            IRInsn* n = (IRInsn*)all.get(i);
            u16 oc = n.opc();
            if (!term && oc == opElementAddr && n.ops().count() == (u32)2 && n.res() != (IRValue*)0)
                {
                i64 bp = parParamOf((IROperand*)n.ops().get((u32)0), pidx, def, slotParam, (u32)0);
                if (bp >= (i64)0 && IRType.isPtr(((IRValue*)g.params().get((u32)bp)).ty()))
                    {
                    i64 kp = parParamOf((IROperand*)n.ops().get((u32)1), pidx, def, slotParam, (u32)0);
                    if (kp < (i64)0 || !IRType.isInt(((IRValue*)g.params().get((u32)kp)).ty()))
                        return (Array*)0;
                    // Used only as the address a load or store goes through.
                    Array* us = (Array*)uses.get((Hashable*)String.withU32(n.res().seq()));
                    for (u32 u = (u32)0; us != (Array*)0 && u < us.count(); u = u + (u32)2)
                        {
                        IRInsn* ui = (IRInsn*)us.get(u);
                        bool mem = ui.isOp(opLoad) || ui.isOp(opLoadVolatile) || ui.isOp(opStore) || ui.isOp(opStoreVolatile);
                        if (!mem || ((Number*)us.get(u + (u32)1)).asU32() != (u32)0)
                            return (Array*)0;
                        }
                    eaOf.set((Hashable*)String.withU32(n.res().seq()), (Object*)Number.withI64(bp * (i64)65536 + kp));
                    continue;
                    }
                }
            bool isLd = !term && (oc == opLoad || oc == opLoadVolatile);
            bool isSt = !term && (oc == opStore || oc == opStoreVolatile);
            if (isLd || isSt)
                {
                if (n.ops().count() < (u32)(isSt ? 2 : 1))
                    return (Array*)0;
                IROperand* a0 = (IROperand*)n.ops().get((u32)0);
                Number* at = a0.kind() == (u8)OPK_USE && a0.val() != (IRValue*)0 ? (Number*)eaOf.get((Hashable*)String.withU32(a0.val().seq())) : (Number*)0;
                String* slot = (String*)0;
                if (at == (Number*)0)
                    {
                    IRInsn* ad = a0.kind() == (u8)OPK_USE && a0.val() != (IRValue*)0 ? (IRInsn*)def.get((Hashable*)String.withU32(a0.val().seq())) : (IRInsn*)0;
                    if (ad == (IRInsn*)0 || !ad.isOp(opAddrOf) || ((IROperand*)ad.ops().get((u32)0)).kind() != (u8)OPK_USE)
                        return (Array*)0;
                    slot = String.withU32(((IROperand*)ad.ops().get((u32)0)).val().seq());
                    }
                else
                    {
                    i64 pk = at.asI64();
                    // Ten digits, so the keys sort as the pairs do.
                    String* key = String.withU32((u32)1000000000 + (u32)pk);
                    Array* pr = new Array();
                    pr.add((Object*)Number.withU32((u32)(pk / (i64)65536)));
                    pr.add((Object*)Number.withU32((u32)(pk % (i64)65536)));
                    pairs.set((Hashable*)key, (Object*)pr);
                    }
                // What a store writes: a pointer parameter only into a slot
                // that holds it; an element's address nowhere.
                for (u32 k = (u32)1; k < n.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)n.ops().get(k);
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                        continue;
                    if (eaOf.get((Hashable*)String.withU32(o.val().seq())) != (Object*)0)
                        return (Array*)0;
                    i64 vp = parParamOf(o, pidx, def, slotParam, (u32)0);
                    if (vp >= (i64)0 && IRType.isPtr(((IRValue*)g.params().get((u32)vp)).ty()))
                        {
                        Number* sp = slot != (String*)0 ? (Number*)slotParam.get((Hashable*)slot) : (Number*)0;
                        if (!isSt || k != (u32)1 || sp == (Number*)0 || sp.asI64() != vp)
                            return (Array*)0;
                        }
                    }
                continue;
                }
            // Anything else may not take a pointer parameter or an element's
            // address, but through a widening or a copy, whose result is
            // checked where it is used.
            bool pass = !term && (oc == opZExt || oc == opSExt || oc == opCopy);
            for (u32 k = (u32)0; !pass && k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                    continue;
                if (eaOf.get((Hashable*)String.withU32(o.val().seq())) != (Object*)0)
                    return (Array*)0;
                i64 vp = parParamOf(o, pidx, def, slotParam, (u32)0);
                if (vp >= (i64)0 && IRType.isPtr(((IRValue*)g.params().get((u32)vp)).ty()))
                    return (Array*)0;
                }
            if (pass && n.ops().count() > (u32)0)
                {
                IROperand* o = (IROperand*)n.ops().get((u32)0);
                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && eaOf.get((Hashable*)String.withU32(o.val().seq())) != (Object*)0)
                    return (Array*)0;
                continue;
                }
            if (term || oc == opPhi)
                continue;
            IROperand* c = n.ops().count() > (u32)0 ? (IROperand*)n.ops().get((u32)0) : (IROperand*)0;
            if (oc == opCall)
                {
                if (c == (IROperand*)0 || c.kind() != (u8)OPK_SYM)
                    return (Array*)0;
                if (!IRRuntime.isTrap(c.name()) && !parMathIntrinsic(c.name())
                    && !libPureFn(c.name(), (u32)1, _ownIdxPure, _ownIdxLits))
                    return (Array*)0;
                continue;
                }
            if (oc == opAddrOf)
                {
                if (c != (IROperand*)0 && c.kind() == (u8)OPK_USE)
                    continue;   // a slot, checked above
                bool lit = c != (IROperand*)0 && c.kind() == (u8)OPK_SYM && _ownIdxLits.get((Hashable*)c.name()) != (Object*)0;
                if (!lit && (n.res() == (IRValue*)0 || uses.get((Hashable*)String.withU32(n.res().seq())) != (Object*)0))
                    return (Array*)0;
                continue;
                }
            if (!IROp.has(oc, OPF_PURE))
                return (Array*)0;
            }
        if (pairs.count() == (u32)0)
            return (Array*)0;
        Array* keys = pairs.allKeys();
        keys.sort();
        Array* out = new Array();
        for (u32 i = (u32)0; i < keys.count(); i = i + (u32)1)
            out.addAll((Array*)pairs.get((Hashable*)keys.get(i)));
        return out;
        }

    // The parameter a value is (#1774), by its index, or -1: the parameter,
    // a widening or copy of one, or a load of a slot that holds one.
    static i64 parParamOf(IROperand* o, Map* pidx, Map* def, Map* slotParam, u32 depth)
        {
        if (depth > (u32)16 || o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
            return (i64)-1;
        String* key = String.withU32(o.val().seq());
        Number* q = (Number*)pidx.get((Hashable*)key);
        if (q != (Number*)0)
            return (i64)q.asU32();
        IRInsn* d = (IRInsn*)def.get((Hashable*)key);
        if (d == (IRInsn*)0 || d.ops().count() == (u32)0)
            return (i64)-1;
        if (d.isOp(opZExt) || d.isOp(opSExt) || d.isOp(opCopy))
            return Lower.parParamOf((IROperand*)d.ops().get((u32)0), pidx, def, slotParam, depth + (u32)1);
        if (!d.isOp(opLoad) && !d.isOp(opLoadVolatile))
            return (i64)-1;
        IROperand* a = (IROperand*)d.ops().get((u32)0);
        IRInsn* ad = a.kind() == (u8)OPK_USE && a.val() != (IRValue*)0 ? (IRInsn*)def.get((Hashable*)String.withU32(a.val().seq())) : (IRInsn*)0;
        if (ad == (IRInsn*)0 || !ad.isOp(opAddrOf) || ((IROperand*)ad.ops().get((u32)0)).kind() != (u8)OPK_USE)
            return (i64)-1;
        Number* sp = (Number*)slotParam.get((Hashable*)String.withU32(((IROperand*)ad.ops().get((u32)0)).val().seq()));
        return sp != (Number*)0 ? sp.asI64() : (i64)-1;
        }

    // Whether an address is an AddrOf of the slot named.
    static bool parSlotIs(IROperand* a, String* skey, Map* def)
        {
        if (a.kind() != (u8)OPK_USE || a.val() == (IRValue*)0)
            return false;
        IRInsn* ad = (IRInsn*)def.get((Hashable*)String.withU32(a.val().seq()));
        if (ad == (IRInsn*)0 || !ad.isOp(opAddrOf) || ad.ops().count() == (u32)0)
            return false;
        IROperand* s = (IROperand*)ad.ops().get((u32)0);
        return s.kind() == (u8)OPK_USE && s.val() != (IRValue*)0 && String.withU32(s.val().seq()).equals(skey);
        }

    // The module's own-index writers (#1774) that are not pure, by name, each
    // with its pairs: what a library's interface says of them.
    final Map* libOwnIdxFns(void)
        {
        Map* out = new Map();
        if (_parFns == (Map*)0)
            return out;
        Map* pure = libPureFns();
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            if (pure.get((Hashable*)f.name()) != (Object*)0)
                continue;
            Array* s = parOwnIdx(f.name());
            if (s != (Array*)0)
                out.set((Hashable*)f.name(), (Object*)s);
            }
        return out;
        }

    // Whether the call `ci` may write through its argument `j`: a function
    // of the program that stores through that parameter, or through a
    // pointer made from it (an element, a member, a cast, a pointer loaded
    // from what it points to, or one kept in a local and read back), or
    // passes such a pointer to a call that may; a call to a function outside
    // the program or through a pointer; and an argument after the parameters
    // a function declares. `seen` holds the function:argument pairs already
    // asked. As the reference.
    final bool parCallMayWrite(IRInsn* ci, u32 j, Set* seen)
        {
        if ((!ci.isOp(opCall) && !ci.isOp(opCallBanked) && !ci.isOp(opCallCloaked)) || ci.ops().count() == 0
            || ((IROperand*)ci.ops().get(0)).kind() != OPK_SYM)
            return true;
        IRFunc* g = (IRFunc*)_parFns.get((Hashable*)((IROperand*)ci.ops().get(0)).name());
        if (g == (IRFunc*)0 || g.blocks().count() == 0 || j + 1 >= g.params().count())
            return true;
        String* key = String.withString(g.name());
        key.appendCString(":");
        key.append(String.withU32(j));
        if (seen.contains((Hashable*)key))
            return false;
        seen.add((Hashable*)key);
        // The pointers made from parameter j, and the locals that hold one.
        Set* from = new Set();
        from.add((Hashable*)String.withU32(((IRValue*)g.params().get(j)).seq()));
        Set* held = new Set();
        Map* def = new Map();
        Array* all = new Array();
        for (u32 b = 0; b < g.blocks().count(); b++)
            {
            IRBlock* bb = (IRBlock*)g.blocks().get(b);
            for (u32 i = 0; i < bb.phis().count(); i++)
                all.add(bb.phis().get(i));
            for (u32 i = 0; i < bb.insns().count(); i++)
                all.add(bb.insns().get(i));
            }
        for (u32 i = 0; i < all.count(); i++)
            {
            IRInsn* ip = (IRInsn*)all.get(i);
            if (ip.res() != (IRValue*)0)
                def.set((Hashable*)String.withU32(ip.res().seq()), (Object*)ip);
            }
        bool grew = true;
        while (grew)
            {
            grew = false;
            for (u32 i = 0; i < all.count(); i++)
                {
                IRInsn* ip = (IRInsn*)all.get(i);
                u32 n = ip.ops().count();
                if ((ip.isOp(opStore) || ip.isOp(opStoreVolatile)) && n >= 2 && Lower.parUseIn((IROperand*)ip.ops().get(1), from))
                    {
                    String* s = Lower.parSlotOf((IROperand*)ip.ops().get(0), def);
                    if (s != (String*)0 && !held.contains((Hashable*)s))
                        {
                        held.add((Hashable*)s);
                        grew = true;
                        }
                    continue;
                    }
                if (ip.res() == (IRValue*)0 || !IRType.isPtr(ip.res().ty()) || from.contains((Hashable*)String.withU32(ip.res().seq())))
                    continue;
                bool isLoad = ip.isOp(opLoad) || ip.isOp(opLoadVolatile);
                bool base = ip.isOp(opElementAddr) || ip.isOp(opFieldAddr) || isLoad;
                bool hit = false;
                if (isLoad && n > 0)
                    {
                    String* s = Lower.parSlotOf((IROperand*)ip.ops().get(0), def);
                    hit = s != (String*)0 && held.contains((Hashable*)s);
                    }
                u32 upto = base ? (n < 1 ? n : 1) : n;
                for (u32 k = 0; k < upto && !hit; k++)
                    hit = Lower.parUseIn((IROperand*)ip.ops().get(k), from);
                if (hit)
                    {
                    from.add((Hashable*)String.withU32(ip.res().seq()));
                    grew = true;
                    }
                }
            }
        for (u32 i = 0; i < all.count(); i++)
            {
            IRInsn* ip = (IRInsn*)all.get(i);
            u32 n = ip.ops().count();
            u16 oc = ip.opc();
            if (oc == opStore || oc == opStoreVolatile || oc == opAggStore || oc == opVStore || oc == opMemCopy || oc == opMemSet)
                {
                if (n > 0 && Lower.parUseIn((IROperand*)ip.ops().get(0), from))
                    return true;
                continue;
                }
            bool call = Lower.parCallsOut(oc);
            if (!call && oc != opAsm)
                continue;
            u32 k0 = call ? 1 : 0;
            u32 tail = call ? 1 : 0;
            for (u32 k = k0; k + tail < n; k++)
                {
                if (!Lower.parUseIn((IROperand*)ip.ops().get(k), from))
                    continue;
                if (!call || parCallMayWrite(ip, k - 1, seen))
                    return true;
                }
            }
        return false;
        }

    // A call, a call through a pointer, or a method's dispatch (the
    // reference's XTIROpcodeCallsOut).
    static bool parCallsOut(u16 oc)
        {
        return oc == opCall || oc == opCallIndirect || oc == opCallCloaked || oc == opCallBanked
            || oc == opCallBankedIndirect || oc == opVTblDispatch || oc == opProtoDispatch;
        }

    // A use of one of the values in `vals` (by sequence number).
    static bool parUseIn(IROperand* o, Set* vals)
        {
        return o.kind() == OPK_USE && o.val() != (IRValue*)0 && vals.contains((Hashable*)String.withU32(o.val().seq()));
        }

    // The local an address names: the value it is pinned to, whichever
    // AddrOf of it the access goes through; else the address itself.
    static String* parSlotOf(IROperand* a, Map* def)
        {
        if (a.kind() != OPK_USE || a.val() == (IRValue*)0)
            return (String*)0;
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(a.val().seq()));
        if (d != (IRInsn*)0 && d.isOp(opAddrOf) && d.ops().count() > 0)
            {
            IROperand* o0 = (IROperand*)d.ops().get(0);
            if (o0.kind() == OPK_USE && o0.val() != (IRValue*)0)
                return String.withU32(o0.val().seq());
            }
        return String.withU32(a.val().seq());
        }

    // A written block that passes a buffer (a captured array or pointer, or
    // a global array) to a call that may write through it (parCallMayWrite),
    // as the pointer itself, at one element for every work item, or at an
    // index computed from data: two items' calls may write the same element.
    // An element at the item's own index (`&c[i]`) is the item's. The first
    // such argument, as the warning words it, or 0. As the reference.
    final String* parCallScatter(IRFunc* f, Array* ivars)
        {
        Map* def = new Map();
        IRValue* iv = (IRValue*)0;
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = 0; i < bb.phis().count(); i++)
                {
                IRInsn* ph = (IRInsn*)bb.phis().get(i);
                if (ph.res() == (IRValue*)0)
                    continue;
                def.set((Hashable*)String.withU32(ph.res().seq()), (Object*)ph);
                if (iv == (IRValue*)0)
                    iv = ph.res();
                }
            for (u32 i = 0; i < bb.insns().count(); i++)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0)
                    def.set((Hashable*)String.withU32(ip.res().seq()), (Object*)ip);
                }
            }
        if (iv == (IRValue*)0 || f.params().count() == 0)
            return (String*)0;
        iv = parInductionVariable(f, def, iv);
        IRValue* selfVal = (IRValue*)f.params().get(0);
        Set* seen = new Set();
        for (u32 b = 0; b < f.blocks().count(); b++)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = 0; i < bb.insns().count(); i++)
                {
                IRInsn* ci = (IRInsn*)bb.insns().get(i);
                if (!Lower.parCallsOut(ci.opc()))
                    continue;
                for (u32 k = 1; k + 1 < ci.ops().count(); k++)
                    {
                    // The buffer the argument points into, and the index of
                    // the element of it, when that is the last step to the
                    // argument.
                    IROperand* o = (IROperand*)ci.ops().get(k);
                    IROperand* idx = (IROperand*)0;
                    String* buf = (String*)0;
                    for (u32 step = 0; step < 32 && o.kind() == OPK_USE; step++)
                        {
                        buf = parBufferOf(o, selfVal, ivars, def);
                        if (buf != (String*)0)
                            break;
                        IRInsn* d = o.val() != (IRValue*)0 ? (IRInsn*)def.get((Hashable*)String.withU32(o.val().seq())) : (IRInsn*)0;
                        if (d == (IRInsn*)0 || d.ops().count() == 0)
                            break;
                        if (d.isOp(opElementAddr) && d.ops().count() >= 2)
                            idx = (IROperand*)d.ops().get(1);
                        else if (d.isOp(opFieldAddr) || d.isOp(opAdd) || d.isOp(opSub))
                            idx = (IROperand*)0;
                        else if (!d.isOp(opBitcast))
                            break;
                        if (d.res() == (IRValue*)0 || !IRType.isPtr(d.res().ty()))
                            break;
                        o = (IROperand*)d.ops().get(0);
                        }
                    // The compiler's own globals: a static initialiser's
                    // guard (`_xtc_sinit_run`) and a class's static data.
                    if (buf == (String*)0 || buf.hasPrefix(String.withCString("__sinit_")) || buf.hasPrefix(String.withCString("__sdata_"))
                        || buf.hasSuffix(String.withCString("$init")))
                        continue;
                    String* shown = String.withCString("'");
                    shown.append(self.parShown(buf));
                    if (idx != (IROperand*)0)
                        {
                        ParIdx* px = parIndex(idx, iv, def, 0);
                        if (!px.affine)
                            px = parGridIndex(idx, iv, selfVal, ivars, def);
                        ParIdx* sx = px.affine ? ParIdx.of(true, px.k, px.c) : parSymIndex(idx, iv, selfVal, def, 0);
                        if (!sx.affine)
                            sx = parGridSym(idx, iv, selfVal, ivars, def);
                        if (sx.affine && sx.k != 0)
                            continue;
                        if (px.affine)
                            {
                            shown.append(parShownIndex(true, px.k, px.c));
                            shown.appendCString("' to a call that may write through it, from every work item");
                            }
                        else
                            shown.appendCString("' at an index computed from data to a call that may write through it");
                        }
                    else
                        shown.appendCString("' to a call that may write through it, from every work item");
                    if (parCallMayWrite(ci, k - 1, seen))
                        return shown;
                    }
                }
            }
        return (String*)0;
        }

    // ── the par kernels: printed and filled into their blocks ───────────

    // Each block's gpuSource() returns a placeholder literal,
    // `__XC_PAR_MSL_<n>__`; give it the kernel's source for the target's GPU
    // (Metal on macOS, PTX for NVIDIA on Windows), or "" when the block
    // stays on the CPU.
    // The kernels as the optimiser leaves them (the reference explains:
    // XTIRParCheck kernelModuleFrom, bug 645). 0 when the round trip is not
    // exact or a pass fails.
    final IRModule* parKernelModule()
        {
        _kPrinted = (String*)0;
        _kSub = (String*)0;
        return parKernelModuleV((u32)0);
        }

    final IRModule* parKernelModuleV(u32 trips)
        {
        return parKernelModuleVT(trips, false);
        }

    // tensor: the copy the blocks with tensors are printed from (the
    // reference's tensor: explains).
    final IRModule* parKernelModuleVT(u32 trips, bool tensor)
        {
        // Nothing to render without a block: the round trip prints and
        // reparses the whole module, and a program with a 64M-element global
        // took two minutes and 23 GB in it for no kernel at all.
        bool any = false;
        for (u32 i = (u32)0; i < _m.funcs().count() && !any; i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            if (f.parKernel() != (u8)PARK_NONE)
                any = true;
            }
        if (!any) return (IRModule*)0;
        bool again = _kPrinted != (String*)0;
        String* printed = _kSub;
        String* whole = (String*)0;
        if (!again)
            {
            // The module printed whole (its size decides the variant below),
            // a piece at a time, and the copies parsed from the part of it
            // that holds what a copy can keep (parKernelSubset).
            String* head = _m.textHead(true);
            Array* ftexts = new Array();
            whole = String.withString(head);
            for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
                {
                String* ft = ((IRFunc*)_m.funcs().get(i)).text();
                ftexts.add((Object*)ft);
                whole.append(ft);
                }
            whole.appendCString("}\n");
            printed = parKernelSubset(_m, head, ftexts);
            }
        IRModule* copy = IrParser.parseText(printed, new IrParser());
        // The round trip must be exact.
        if (copy == (IRModule*)0 || (!again && !copy.text().equals(printed))) return (IRModule*)0;
        if (!again)
            {
            _kPrinted = whole;
            _kSub = printed;
            }
        Map* byName = new Map();
        for (u32 i = (u32)0; i < copy.funcs().count(); i = i + (u32)1)
            byName.set((Hashable*)((IRFunc*)copy.funcs().get(i)).name(), copy.funcs().get(i));
        Array* keep = new Array();
        Map* seen = new Map();
        Array* work = new Array();
        for (u32 i = (u32)0; i < copy.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)copy.funcs().get(i);
            if (f.parKernel() != (u8)PARK_NONE)
                {
                work.add((Object*)f);
                seen.set((Hashable*)f.name(), (Object*)f.name());
                }
            }
        if (work.count() == (u32)0) return (IRModule*)0;
        // The tensor copy keeps ParSoftFloat's routines (the reference
        // explains).
        if (tensor)
            for (u32 i = (u32)0; i < copy.funcs().count(); i = i + (u32)1)
                {
                IRFunc* f = (IRFunc*)copy.funcs().get(i);
                if ((f.name().hasPrefix(String.withCString("xcF")) || f.name().hasPrefix(String.withCString("xcSf")))
                    && seen.get((Hashable*)f.name()) == (Object*)0)
                    {
                    work.add((Object*)f);
                    seen.set((Hashable*)f.name(), (Object*)f.name());
                    }
                }
        while (work.count() > (u32)0)
            {
            IRFunc* f = (IRFunc*)work.get(work.count() - (u32)1);
            work.removeLast();
            keep.add((Object*)f);
            for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                {
                IRBlock* blk = (IRBlock*)f.blocks().get(b);
                for (u32 k = (u32)0; k < blk.insns().count(); k = k + (u32)1)
                    {
                    IRInsn* ip = (IRInsn*)blk.insns().get(k);
                    if (!ip.isOp(opCall) || ip.ops().count() == 0) continue;
                    IROperand* o0 = (IROperand*)ip.ops().get((u32)0);
                    if (o0.kind() != (u8)OPK_SYM) continue;
                    String* nm = o0.name();
                    // Not the standard output library (the reference explains).
                    if (nm != (String*)0 && byName.get((Hashable*)nm) != (Object*)0 && seen.get((Hashable*)nm) == (Object*)0
                        && !nm.hasPrefix(String.withCString("Stdio$")))
                        {
                        seen.set((Hashable*)nm, (Object*)nm);
                        work.add(byName.get((Hashable*)nm));
                        }
                    }
                }
            }
        copy.funcs().removeAll();
        for (u32 i = (u32)0; i < keep.count(); i = i + (u32)1)
            copy.funcs().add(keep.get(i));
        // A row block whose item is one inner loop of independent elements:
        // its kernel walks the elements, one a thread (#16). The CPU keeps
        // the row form, which is many times faster there.
        for (u32 i = (u32)0; i < keep.count(); i = i + (u32)1)
            {
            IRFunc* kfn = (IRFunc*)keep.get(i);
            if (kfn.parKernel() == (u8)PARK_NONE || kfn.name().byteLength() <= (u32)4)
                continue;
            String* cls = kfn.name().substringBytes((u32)0, kfn.name().byteLength() - (u32)4);
            Number* kk = (Number*)_parRowsK.get((Hashable*)cls);
            if (kk != (Number*)0 && parGridRewrite(kfn, kk.asI64()))
                _parXGrid.set((Hashable*)cls, (Object*)kk);
            }
        // An array reduction over 8- or 16-bit elements: the kernel works on
        // a 32-bit copy of the array, which the runtime widens and narrows
        // (#143 3f).
        for (u32 i = (u32)0; i < keep.count(); i = i + (u32)1)
            {
            IRFunc* kfn = (IRFunc*)keep.get(i);
            if (kfn.parKernel() == (u8)PARK_NONE || !kfn.name().hasPrefix(String.withCString("ParImpl$"))
                || !kfn.name().hasSuffix(String.withCString("$run")))
                continue;
            String* cls = kfn.name().substringBytes((u32)0, kfn.name().byteLength() - (u32)4);
            parNarrowArrays(kfn, copy, cls);
            }
        Opt* opt = Opt.atLevel((u32)3, OptProfile.forTarget(String.withCString("arm64")));
        opt.setEscTrips(trips);
        if (tensor)
            opt.setTensorFields(_ptfMap);
        opt.parKernels(copy);
        if (opt.failed()) return (IRModule*)0;
        if (tensor)
            {
            _ptfOK = opt.tensorFieldsDone();
            return copy;
            }
        _kChanged = opt.escChanged();
        return copy;
        }

    // The text the copies (the plain one, the variant's, the tensor blocks')
    // are parsed from: the head and the functions any copy can keep, the
    // kernels, ParSoftFloat's routines and what they call, as
    // parKernelModuleVT walks them. A function parses alone, so a copy of
    // this has the same functions as one of the whole module once the rest
    // are dropped; parsing the whole module for each copy cost a unit with
    // many par blocks seconds.
    final String* parKernelSubset(IRModule* copy, String* head, Array* ftexts)
        {
        Map* byName = new Map();
        for (u32 i = (u32)0; i < copy.funcs().count(); i = i + (u32)1)
            byName.set((Hashable*)((IRFunc*)copy.funcs().get(i)).name(), copy.funcs().get(i));
        Map* seen = new Map();
        Array* work = new Array();
        for (u32 i = (u32)0; i < copy.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)copy.funcs().get(i);
            if (f.parKernel() != (u8)PARK_NONE || f.name().hasPrefix(String.withCString("xcF"))
                || f.name().hasPrefix(String.withCString("xcSf")))
                {
                work.add((Object*)f);
                seen.set((Hashable*)f.name(), (Object*)f.name());
                }
            }
        while (work.count() > (u32)0)
            {
            IRFunc* f = (IRFunc*)work.get(work.count() - (u32)1);
            work.removeLast();
            for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                {
                IRBlock* blk = (IRBlock*)f.blocks().get(b);
                for (u32 k = (u32)0; k < blk.insns().count(); k = k + (u32)1)
                    {
                    IRInsn* ip = (IRInsn*)blk.insns().get(k);
                    if (!ip.isOp(opCall) || ip.ops().count() == 0) continue;
                    IROperand* o0 = (IROperand*)ip.ops().get((u32)0);
                    if (o0.kind() != (u8)OPK_SYM) continue;
                    String* nm = o0.name();
                    if (nm != (String*)0 && byName.get((Hashable*)nm) != (Object*)0 && seen.get((Hashable*)nm) == (Object*)0
                        && !nm.hasPrefix(String.withCString("Stdio$")))
                        {
                        seen.set((Hashable*)nm, (Object*)nm);
                        work.add(byName.get((Hashable*)nm));
                        }
                    }
                }
            }
        String* out = String.withString(head);
        for (u32 i = (u32)0; i < copy.funcs().count(); i = i + (u32)1)
            if (seen.get((Hashable*)((IRFunc*)copy.funcs().get(i)).name()) != (Object*)0)
                out.append((String*)ftexts.get(i));
        out.appendCString("}\n");
        return out;
        }

    // Each printer on the optimised kernel first, then the plain one if that
    // declines (the reference explains). The printers read _m for context.
    final String* parPtxK(IRFunc* f, IRFunc* kf, IRModule* km)
        {
        if (_parKOnly)
            {
            IRModule* sk = _m;
            _m = km;
            String* rk = self.parPtx(kf);
            _m = sk;
            return rk;
            }
        if (kf != (IRFunc*)0)
            {
            IRModule* sm = _m;
            _m = km;
            String* r = self.parPtx(kf);
            _m = sm;
            _mWhy = (String*)0;
            if (r != (String*)0) return r;
            }
        return self.parPtx(f);
        }
    final Array* parSpirvK(IRFunc* f, IRFunc* kf, IRModule* km)
        {
        if (_parKOnly)
            {
            IRModule* sk = _m;
            _m = km;
            bool okk = self.parSpirv(kf);
            _m = sk;
            return okk ? _sOut : (Array*)0;
            }
        if (kf != (IRFunc*)0)
            {
            IRModule* sm = _m;
            _m = km;
            bool ok = self.parSpirv(kf);
            _m = sm;
            _mWhy = (String*)0;
            if (ok) return _sOut;
            }
        return self.parSpirv(f) ? _sOut : (Array*)0;
        }
    final String* parMslK(IRFunc* f, IRFunc* kf, IRModule* km)
        {
        if (_parKOnly)
            {
            IRModule* sk = _m;
            _m = km;
            String* rk = self.parMsl(kf);
            _m = sk;
            return rk;
            }
        if (kf != (IRFunc*)0)
            {
            IRModule* sm = _m;
            _m = km;
            String* r = self.parMsl(kf);
            _m = sm;
            _mWhy = (String*)0;
            if (r != (String*)0) return r;
            }
        return self.parMsl(f);
        }
    final String* parWgslK(IRFunc* f, IRFunc* kf, IRModule* km)
        {
        if (_parKOnly)
            {
            IRModule* sk = _m;
            _m = km;
            bool okk = self.parWgsl(kf);
            _m = sk;
            return okk ? _wgOut : (String*)0;
            }
        if (kf != (IRFunc*)0)
            {
            IRModule* sm = _m;
            _m = km;
            bool ok = self.parWgsl(kf);
            _m = sm;
            _mWhy = (String*)0;
            if (ok) return _wgOut;
            }
        return self.parWgsl(f) ? _wgOut : (String*)0;
        }

    final void parFillSources()
        {
        // Each block's tensor fields, by their hidden fields' names (the
        // parser's `__par_<t>_d` and the rest follow it). As the reference.
        _ptfMap = new Map();
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            if (f.parKernel() != (u8)PARK_BLOCK || !f.name().hasSuffix(String.withCString("$run")))
                continue;
            Array* names = parIvarNames(f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4));
            Map* fm = new Map();
            for (u32 k = (u32)0; k < names.count(); k = k + (u32)1)
                {
                String* dn = String.withCString("__par_");
                dn.append((String*)names.get(k));
                dn.appendCString("_d");
                for (u32 q = (u32)0; q < names.count(); q = q + (u32)1)
                    if (((String*)names.get(q)).equals(dn))
                        {
                        fm.set((Hashable*)String.withI64((i64)(k + (u32)1)), (Object*)Number.withI64((i64)(q + (u32)1)));
                        break;
                        }
                }
            if (fm.count() > (u32)0)
                _ptfMap.set((Hashable*)f.name(), (Object*)fm);
            }
        _ptfOK = new Map();
        IRModule* kmod = parKernelModule();
        Map* kfns = new Map();
        if (kmod != (IRModule*)0)
            for (u32 i = (u32)0; i < kmod.funcs().count(); i = i + (u32)1)
                kfns.set((Hashable*)((IRFunc*)kmod.funcs().get(i)).name(), kmod.funcs().get(i));
        // XTGPU_ESC_TRIPS=<n> sets the variant's trips, 0 or 1 for none; not
        // for a module whose printed text is past 64 MB.
        _kvTrips = (u32)8;
        u8* et = _xt_getenv("XTGPU_ESC_TRIPS");
        if (et != (u8*)0 && et[0] != (u8)0)
            {
            _kvTrips = (u32)0;
            for (u32 k = (u32)0; et[k] >= (u8)'0' && et[k] <= (u8)'9'; k = k + (u32)1)
                _kvTrips = _kvTrips * (u32)10 + (u32)(et[k] - (u8)'0');
            }
        _kvMod = (IRModule*)0;
        _kvFns = new Map();
        _kslMod = (IRModule*)0;
        _kslFns = new Map();
        bool kvBig = kmod != (IRModule*)0 && _kvTrips >= (u32)2 && _kPrinted != (String*)0
            && _kPrinted.byteLength() > ((u32)64 << (u32)20);
        if (kvBig)
            {
            // Skipping them looks the same from outside as a module with no
            // escape loop; XC_OPT_CAPS says so (#334), as the optimiser's
            // caps do. As the reference.
            u8* caps = _xt_getenv("XC_OPT_CAPS");
            if (caps != (u8*)0 && caps[0] != (u8)0)
                Stdio.error(String.withFormat("xcc: note: the GPU escape-trip kernel variants were skipped: the kernel module's text is %u MB, past 64 MB\n",
                                              _kPrinted.byteLength() >> (u32)20));
            }
        if (kmod != (IRModule*)0 && _kvTrips >= (u32)2 && _kPrinted != (String*)0
            && _kPrinted.byteLength() <= ((u32)64 << (u32)20))
            {
            _kvMod = parKernelModuleV(_kvTrips);
            if (_kvMod != (IRModule*)0)
                for (u32 i = (u32)0; i < _kvMod.funcs().count(); i = i + (u32)1)
                    {
                    IRFunc* g = (IRFunc*)_kvMod.funcs().get(i);
                    for (u32 k = (u32)0; k < _kChanged.count(); k = k + (u32)1)
                        if (((String*)_kChanged.get(k)).equals(g.name()))
                            _kvFns.set((Hashable*)g.name(), (Object*)g);
                    }
            }
        // The blocks with tensors, from a copy of their own.
        IRModule* ktmod = kmod != (IRModule*)0 && _ptfMap.count() > (u32)0 ? parKernelModuleVT((u32)0, true) : (IRModule*)0;
        Map* ktfns = new Map();
        if (ktmod != (IRModule*)0)
            for (u32 i = (u32)0; i < ktmod.funcs().count(); i = i + (u32)1)
                ktfns.set((Hashable*)((IRFunc*)ktmod.funcs().get(i)).name(), ktmod.funcs().get(i));
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            if (f.parKernel() != (u8)PARK_BLOCK)
                continue;
            // Its arrays of structs as arrays of words, in the copies the
            // kernels are printed from (parWordStructs). A block with tensors
            // is printed from the tensor copy.
            bool tblock = ktmod != (IRModule*)0 && _ptfMap.get((Hashable*)f.name()) != (Object*)0;
            IRModule* km = tblock ? ktmod : kmod;
            IRFunc* kf = (IRFunc*)(tblock ? ktfns : kfns).get((Hashable*)f.name());
            IRModule* sm = _m;
            _mWordWhy = (String*)0;
            _mStructsSeen = false;
            if (kf != (IRFunc*)0)
                {
                _m = km;
                _mWordWhy = parWordStructs(kf);
                }
            IRFunc* kvf = _kvFns.count() > (u32)0 ? (IRFunc*)_kvFns.get((Hashable*)f.name()) : (IRFunc*)0;
            if (kvf != (IRFunc*)0)
                {
                _m = _kvMod;
                parWordStructs(kvf);
                }
            _m = sm;
            parFillBlock(f, kf, km);
            _mWordWhy = (String*)0;
            }
        _kvMod = (IRModule*)0;
        _kvFns = (Map*)0;
        _ptfMap = (Map*)0;
        }

    // The IR outliner's blocks (stage 4): each made after lowering, in the
    // optimiser, on SSA, as a record read by field. Each gets the class
    // declaration a parser block would have had (ParChunk's, then a field per
    // capture and accumulator), so the printers name its fields, and is
    // printed from itself: it is already in the optimised shape.
    final void parFillOutlined(IRModule* m, Array* blocks)
        {
        IRModule* saved = _m;
        _m = m;
        // The symbols as they are now (a C program's globals were read into
        // the module after the parser's blocks were checked): the footprints
        // look their arrays up here.
        if (_parSyms == (Map*)0)
            _parSyms = new Map();
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
            _parSyms.set((Hashable*)((IRSymbol*)m.syms().get(i)).name(), m.syms().get(i));
        // The printers may change what they print: they print from a copy,
        // the kernel module the parser's blocks are printed from (the blocks
        // and what they call, cleaned up by the kernel passes), and write
        // into the real module's placeholders. A plain copy where that fails.
        IRModule* copy = parKernelModule();
        if (copy == (IRModule*)0)
            copy = IrParser.parseText(m.text(), new IrParser());
        if (copy == (IRModule*)0)
            {
            _m = saved;
            return;
            }
        for (u32 i = (u32)0; i < blocks.count(); i = i + (u32)1)
            {
            ParOutBlock* b = (ParOutBlock*)blocks.get(i);
            Node* d = Node.withName((u16)nkClassDecl, b.cls());
            d.setOp(String.withCString("ParChunk"));
            for (u32 k = (u32)0; k < b.fieldTypes().count(); k = k + (u32)1)
                {
                Node* v = Node.withName((u16)nkVariableDecl, String.withFormat("c%u", k));
                v.setOp((String*)b.fieldTypes().get(k));
                d.add(v);
                }
            _classDecls.set((Hashable*)b.cls(), (Object*)d);
            IRFunc* f = (IRFunc*)0;
            String* rn = String.withFormat("%s$run", b.cls().cString());
            for (u32 k = (u32)0; k < copy.funcs().count() && f == (IRFunc*)0; k = k + (u32)1)
                if (((IRFunc*)copy.funcs().get(k)).name().equals(rn))
                    f = (IRFunc*)copy.funcs().get(k);
            if (f != (IRFunc*)0)
                {
                _mWhy = (String*)0;
                _mMslWhy = (String*)0;
                // Layouts the rewrite adds belong to the copy it prints from.
                _m = copy;
                _mWordWhy = parWordStructs(f);
                _m = m;
                _mFieldWhere = b.where();
                parFillBlock(f, f, copy);
                _mFieldWhere = (String*)0;
                if (_mWordWhy != (String*)0 && _mMslWhy != (String*)0)
                    _mMslWhy = _mWordWhy;
                _mWordWhy = (String*)0;
                // XC_PAR_OUTLINE_TRACE: why a block has no GPU form (the
                // Metal form's reason, else the last form's).
                String* why = _mMslWhy != (String*)0 ? _mMslWhy : _mWhy;
                if (why != (String*)0 && Platform.env(String.withCString("XC_PAR_OUTLINE_TRACE")).byteLength() > (u32)0)
                    Stdio.error(String.withFormat("outline: %s: no GPU form: %s\n", b.cls().cString(), why.cString()));
                }
            }
        _m = saved;
        }

    // An array of structs in a kernel copy (a global's, or a captured
    // pointer's), as the array of words it is in memory, so the printers hold
    // it as any array of numbers. The word is the struct's one number type
    // when its fields are all that type, packed; else a 32-bit word (16- or
    // 8-bit when no field is wider). Element i starts at word i * (size /
    // word), and a field at byte offset o is read from word o / word: a field
    // of the word's width reinterpreted, a narrower one shifted out of its
    // word (and written back into it with the bytes around it kept), an
    // 8-byte one as two 32-bit words. The host's layout is kept as it is,
    // padding and nested structs included. An array whose element or field
    // addresses are used any other way (a whole element copied, a field's
    // address passed on) stays as it is, and the kernel declines it. Nothing
    // changes outside the copy.
    // -Wpar-fields (#146, stage 1): what one use of an address into an
    // array of structs does with the element: loads or stores the field at
    // that offset, or (the element's own address, or a field's address passed
    // on) uses the element whole.
    final void parNoteFieldUse(IRInsn* ip, u32 k, bool root, String* key, u32 off, String* t,
                               Map* rd, Map* wr, Map* whole)
        {
        bool load = ip.isOp(opLoad);
        bool store = ip.isOp(opStore) && ip.ops().count() >= (u32)2;
        if (root || k != (u32)0 || (!load && !store))
            {
            whole.set((Hashable*)key, (Object*)key);
            return;
            }
        Map* m = load ? rd : wr;
        Map* fm = (Map*)m.get((Hashable*)key);
        if (fm == (Map*)0)
            {
            fm = new Map();
            m.set((Hashable*)key, (Object*)fm);
            }
        Array* at = new Array();
        at.add((Object*)Number.with(off));
        at.add((Object*)t);
        fm.set((Hashable*)String.withU32(off), (Object*)at);
        }

    // The name of the field at byte offset off of layout l (a nested one as
    // `outer.inner`), from the struct's declaration when the layout is a
    // named struct's; else `+<offset>`.
    // The name of the struct whose layout is module layout n, or 0 (a C
    // program's structs, read from clang's IR, have none here).
    final String* parStructName(u32 n)
        {
        if (_layoutIds == (Map*)0)
            return (String*)0;
        Array* ks = _layoutIds.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            Number* ix = (Number*)_layoutIds.get((Hashable*)ks.get(i));
            if (ix != (Number*)0 && ix.asU32() == n && structDeclFor((String*)ks.get(i)) != (Node*)0)
                return (String*)ks.get(i);
            }
        return (String*)0;
        }

    final String* parFieldName(IRLayout* l, u32 n, u32 off, u32 depth)
        {
        String* sn = parStructName(n);
        Node* decl = sn != (String*)0 ? structDeclFor(sn) : (Node*)0;
        if (decl == (Node*)0 || decl.kidCount() != l.fieldCount() || depth > (u32)8)
            return String.withFormat("+%u", off);
        for (u32 i = (u32)0; i < l.fieldCount(); i = i + (u32)1)
            {
            u32 lo = l.offsetAt(i);
            u32 hi = i + (u32)1 < l.fieldCount() ? l.offsetAt(i + (u32)1) : l.size();
            if (off < lo || off >= hi)
                continue;
            String* nm = String.withString(decl.kid(i).name());
            String* ft = l.typeAt(i);
            IRLayout* inner = self.mslLayoutOf(ft);
            if (inner != (IRLayout*)0 && !inner.isArray())
                {
                u32 m = (u32)0;
                for (u32 q = (u32)4; q < ft.byteLength() && ft.byteAt(q) >= (u8)'0' && ft.byteAt(q) <= (u8)'9'; q = q + (u32)1)
                    m = m * (u32)10 + (u32)(ft.byteAt(q) - (u8)'0');
                nm.appendCString(".");
                nm.append(parFieldName(inner, m, off - lo, depth + (u32)1));
                }
            else if (inner != (IRLayout*)0 || off != lo)
                nm.append(String.withFormat("+%u", off - lo));
            return nm;
            }
        return String.withFormat("+%u", off);
        }

    // A field list, `x, y`, and the bytes those fields cover.
    final String* parFieldList(IRLayout* l, u32 n, Map* fm, u32* bytes)
        {
        String* out = new String();
        if (fm == (Map*)0)
            return out;
        // In offset order.
        Array* offs = new Array();
        Array* ks = fm.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            Array* e = (Array*)fm.get((Hashable*)ks.get(i));
            u32 v = ((Number*)e.get((u32)0)).asU32();
            u32 at = offs.count();
            for (u32 q = (u32)0; q < offs.count(); q = q + (u32)1)
                if (((Number*)((Array*)offs.get(q)).get((u32)0)).asU32() > v && at == offs.count())
                    at = q;
            offs.insert(at, (Object*)e);
            }
        for (u32 i = (u32)0; i < offs.count(); i = i + (u32)1)
            {
            Array* e = (Array*)offs.get(i);
            if (i > (u32)0)
                out.appendCString(", ");
            String* nm = parFieldName(l, n, ((Number*)e.get((u32)0)).asU32(), (u32)0);
            out.append(nm);
            // An unnamed one (a C struct's) says its type.
            if (nm.byteLength() > (u32)0 && nm.byteAt((u32)0) == (u8)'+')
                {
                out.appendCString(" ");
                out.append((String*)e.get((u32)1));
                }
            *bytes = *bytes + IRType.storageBytes((String*)e.get((u32)1), (u32)8);
            }
        return out;
        }

    // The report for one block, a line for each array of structs it uses:
    // the fields it reads and writes, the bytes of each element those cover,
    // and whether a copy holding only those fields (one array per field)
    // would move less than the copy of whole elements. The sliced form is
    // worth building when the fields used are at most half the element; an
    // element used whole has only the in-place form.
    final Array* parFieldReport(Array* keys, Map* sty, Map* rd, Map* wr, Map* whole)
        {
        Array* out = new Array();
        for (u32 q = (u32)0; q < keys.count(); q = q + (u32)1)
            {
            String* key = (String*)keys.get(q);
            String* st = (String*)sty.get((Hashable*)key);
            IRLayout* l = self.mslLayoutOf(st);
            if (l == (IRLayout*)0 || l.size() == (u32)0)
                continue;
            u32 n = (u32)0;
            for (u32 i = (u32)4; i < st.byteLength() && st.byteAt(i) >= (u8)'0' && st.byteAt(i) <= (u8)'9'; i = i + (u32)1)
                n = n * (u32)10 + (u32)(st.byteAt(i) - (u8)'0');
            String* sn = parStructName(n);
            String* arr = sn != (String*)0 ? String.withFormat("its array of %s (%u bytes an element)", sn.cString(), l.size())
                                           : String.withFormat("its array of %u-byte structs", l.size());
            String* line = new String();
            if (whole.get((Hashable*)key) != (Object*)0)
                {
                line.appendCString("uses whole elements of ");
                line.append(arr);
                line.appendCString(", so only the in-place copy applies");
                out.add((Object*)line);
                continue;
                }
            Map* r = (Map*)rd.get((Hashable*)key);
            Map* w = (Map*)wr.get((Hashable*)key);
            // The bytes used: each field once, read or written.
            Map* used = new Map();
            for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
                {
                Map* fm = pass == (u32)0 ? r : w;
                if (fm == (Map*)0)
                    continue;
                Array* ks = fm.allKeys();
                for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
                    used.set((Hashable*)ks.get(i), fm.get((Hashable*)ks.get(i)));
                }
            u32 rb = (u32)0;
            u32 wb = (u32)0;
            u32 ub = (u32)0;
            String* rl = parFieldList(l, n, r, &rb);
            String* wl = parFieldList(l, n, w, &wb);
            parFieldList(l, n, used, &ub);
            if (rl.byteLength() > (u32)0)
                {
                line.appendCString("reads ");
                line.append(rl);
                }
            if (wl.byteLength() > (u32)0)
                {
                line.appendCString(rl.byteLength() > (u32)0 ? " and writes " : "writes ");
                line.append(wl);
                }
            line.appendCString(" of ");
            line.append(arr);
            line.append(String.withFormat(": %u of %u bytes an element; ", ub, l.size()));
            if (ub * (u32)2 <= l.size())
                line.append(String.withFormat("a copy of those fields alone would move %u bytes an element to the GPU and %u back, where whole elements move %u and %u",
                                              rb, wb, l.size(), wb > (u32)0 ? l.size() : (u32)0));
            else
                line.appendCString("it uses most of each element, so the in-place copy stays");
            out.add((Object*)line);
            }
        return out.count() > (u32)0 ? out : (Array*)0;
        }

    final String* parWordStructs(IRFunc* f)
        {
        return parStructsRewrite(f, (String*)0);
        }

    // Every use of `from` (an operand's value) becomes the operand `to`.
    final void parReplaceUses(IRFunc* f, IRValue* from, IROperand* to)
        {
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            Array* all = new Array();
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) all.add(bb.phis().get(i));
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) all.add(bb.insns().get(i));
            if (bb.term() != (IRInsn*)0) all.add((Object*)bb.term());
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)all.get(i);
                for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() == from)
                        ip.ops().set(k, (Object*)to);
                    }
                }
            }
        }

    // A decimal string's value.
    final u32 parDecimal(String* s)
        {
        u32 v = (u32)0;
        for (u32 i = (u32)0; i < s.byteLength() && s.byteAt(i) >= (u8)'0' && s.byteAt(i) <= (u8)'9'; i = i + (u32)1)
            v = v * (u32)10 + (u32)(s.byteAt(i) - (u8)'0');
        return v;
        }

    // A map's offset keys (decimal strings), ascending.
    final Array* parSortedOffsets(Map* m)
        {
        Array* out = new Array();
        Array* ks = m.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            String* k = (String*)ks.get(i);
            u32 v = parDecimal(k);
            u32 at = out.count();
            for (u32 q = (u32)0; q < out.count(); q = q + (u32)1)
                if (parDecimal((String*)out.get(q)) > v && at == out.count())
                    at = q;
            out.insert(at, (Object*)k);
            }
        return out;
        }

    // The word rewrite, and in the sliced copy (#146: `slices` given) the
    // slice rewrite first: each captured array of structs the block uses by
    // fields alone, at its items' own elements, in fewer bytes than an
    // element, gets one pointer field per field it touches, appended to the
    // block's object in this copy, and each access reads that field's slice at
    // the element's index instead. `slices` gets the header words. As the
    // reference (XTParStructsRewrite).
    final String* parStructsRewrite(IRFunc* f, String* slices)
        {
        if (f.params().count() == (u32)0)
            return (String*)0;
        IRValue* selfV = (IRValue*)f.params().get((u32)0);
        Map* def = new Map();
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0)
                    def.set((Hashable*)String.withU32(ip.res().seq()), (Object*)ip);
                }
            }
        Map* phiDef = new Map();
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.phis().get(i);
                if (ip.res() != (IRValue*)0)
                    phiDef.set((Hashable*)String.withU32(ip.res().seq()), (Object*)ip);
                }
            }
        String* why = (String*)0;
        // The arrays: a global's address, or a captured pointer loaded from
        // the block's object, whose element is a struct with a word.
        Map* baseOf = new Map();    // base value seq -> its array's key
        Map* sty = new Map();       // key -> the struct type
        Map* bad = new Map();       // key -> declined
        Array* keys = new Array();
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() == (IRValue*)0 || ip.ops().count() == (u32)0 || !self.mslIsPtr(ip.res().ty()))
                    continue;
                String* st = self.mslPointee(ip.res().ty());
                IRLayout* sl = self.mslLayoutOf(st);
                if (sl == (IRLayout*)0 || sl.isArray() || self.parWordOf(st) == (String*)0)
                    continue;
                IROperand* o0 = (IROperand*)ip.ops().get((u32)0);
                String* key = (String*)0;
                if (ip.isOp(opAddrOf) && ip.ops().count() == 1 && o0.kind() == OPK_SYM)
                    key = String.withFormat("g%s", o0.name().cString());
                else if (ip.isOp(opLoad) && o0.kind() == OPK_USE && o0.val() != (IRValue*)0)
                    {
                    IRInsn* fa = (IRInsn*)def.get((Hashable*)String.withU32(o0.val().seq()));
                    if (fa != (IRInsn*)0 && fa.isOp(opFieldAddr) && fa.ops().count() == 2
                        && ((IROperand*)fa.ops().get((u32)0)).kind() == (u8)OPK_USE
                        && ((IROperand*)fa.ops().get((u32)0)).val() == selfV
                        && ((IROperand*)fa.ops().get((u32)1)).kind() == (u8)OPK_IMMI)
                        key = String.withFormat("b%ld", ((IROperand*)fa.ops().get((u32)1)).imm());
                    }
                if (key == (String*)0)
                    continue;
                if (sty.get((Hashable*)key) == (Object*)0)
                    {
                    sty.set((Hashable*)key, (Object*)st);
                    keys.add((Object*)key);
                    }
                else if (!((String*)sty.get((Hashable*)key)).equals(st))
                    bad.set((Hashable*)key, (Object*)key);
                baseOf.set((Hashable*)String.withU32(ip.res().seq()), (Object*)key);
                }
            }
        if (keys.count() == (u32)0)
            return (String*)0;
        // The addresses into them: an element's (the root), and a field's or
        // a nested field's, each at a byte offset from its element.
        Map* cKey = new Map();      // value seq -> key
        Map* cOff = new Map();      // value seq -> byte offset in the element
        Map* cTy = new Map();       // value seq -> the type there
        Map* cRoot = new Map();     // value seq -> the element's address
        // -Wpar-fields (#146): the fields each array's element is read and
        // written at (key -> byte offset -> type), and the arrays an element
        // is used whole in. Only seen here; nothing below reads them.
        Map* fuRead = new Map();
        Map* fuWrite = new Map();
        Map* fuWhole = new Map();
        for (u32 pass = (u32)0; pass < (u32)4; pass = pass + (u32)1)
            for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)f.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* ip = (IRInsn*)bb.insns().get(i);
                    if (ip.res() == (IRValue*)0 || ip.ops().count() != (u32)2)
                        continue;
                    String* rk = String.withU32(ip.res().seq());
                    if (cKey.get((Hashable*)rk) != (Object*)0)
                        continue;
                    IROperand* o0 = (IROperand*)ip.ops().get((u32)0);
                    IROperand* o1 = (IROperand*)ip.ops().get((u32)1);
                    if (o0.kind() != (u8)OPK_USE || o0.val() == (IRValue*)0)
                        continue;
                    String* vk = String.withU32(o0.val().seq());
                    String* bk = (String*)baseOf.get((Hashable*)vk);
                    if (bk != (String*)0)
                        {
                        if (ip.isOp(opElementAddr))
                            {
                            cKey.set((Hashable*)rk, (Object*)bk);
                            cOff.set((Hashable*)rk, (Object*)Number.with((u32)0));
                            cTy.set((Hashable*)rk, sty.get((Hashable*)bk));
                            cRoot.set((Hashable*)rk, (Object*)ip.res());
                            }
                        continue;
                        }
                    String* ck = (String*)cKey.get((Hashable*)vk);
                    if (ck == (String*)0 || o1.kind() != (u8)OPK_IMMI || o1.imm() < (i64)0)
                        continue;
                    IRLayout* l = self.mslLayoutOf((String*)cTy.get((Hashable*)vk));
                    u32 off = ((Number*)cOff.get((Hashable*)vk)).asU32();
                    bool isRoot = (IRValue*)cRoot.get((Hashable*)vk) == o0.val();
                    // A struct's field, or an element of an array inside one
                    // (an element's own address offset is not that).
                    bool field = ip.isOp(opFieldAddr) && l != (IRLayout*)0 && !l.isArray();
                    bool inner = ip.isOp(opElementAddr) && l != (IRLayout*)0 && l.isArray() && !isRoot;
                    if ((!field && !inner) || o1.imm() >= (i64)l.fieldCount())
                        continue;
                    cKey.set((Hashable*)rk, (Object*)ck);
                    cOff.set((Hashable*)rk, (Object*)Number.with(off + l.offsetAt((u32)o1.imm())));
                    cTy.set((Hashable*)rk, (Object*)l.typeAt((u32)o1.imm()));
                    cRoot.set((Hashable*)rk, cRoot.get((Hashable*)vk));
                    }
                }
        // Every use of them must be one of those, or a load or store of a
        // field the word holds; a field of the word's own type is a pointer
        // to a word and may be used as any.
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            Array* all = new Array();
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) all.add(bb.phis().get(i));
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) all.add(bb.insns().get(i));
            if (bb.term() != (IRInsn*)0) all.add((Object*)bb.term());
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)all.get(i);
                bool resIn = ip.res() != (IRValue*)0 && cKey.get((Hashable*)String.withU32(ip.res().seq())) != (Object*)0;
                for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(k);
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                        continue;
                    String* vk = String.withU32(o.val().seq());
                    String* bk = (String*)baseOf.get((Hashable*)vk);
                    String* ck = (String*)cKey.get((Hashable*)vk);
                    if (bk != (String*)0)
                        {
                        if (!(k == 0 && resIn && ip.isOp(opElementAddr)))
                            {
                            bad.set((Hashable*)bk, (Object*)bk);
                            fuWhole.set((Hashable*)bk, (Object*)bk);
                            }
                        continue;
                        }
                    if (ck == (String*)0)
                        continue;
                    if (k == (u32)0 && resIn)
                        continue;
                    String* t = (String*)cTy.get((Hashable*)vk);
                    String* wt = self.parWordOf((String*)sty.get((Hashable*)ck));
                    bool root = (IRValue*)cRoot.get((Hashable*)vk) == o.val();
                    parNoteFieldUse(ip, k, root, ck, ((Number*)cOff.get((Hashable*)vk)).asU32(), t, fuRead, fuWrite, fuWhole);
                    if (!root && t.equals(wt) && ((Number*)cOff.get((Hashable*)vk)).asU32() % self.gpuBytes(wt) == (u32)0)
                        continue;
                    bool access = k == 0 && !root && (ip.isOp(opLoad)
                                  || (ip.isOp(opStore) && ip.ops().count() >= 2));
                    if (!access || !self.parWordHolds(wt, t, ((Number*)cOff.get((Hashable*)vk)).asU32()))
                        bad.set((Hashable*)ck, (Object*)ck);
                    // A field narrower than its word is written with the
                    // bytes around it, which another work item writing
                    // another field of the element would lose: only at the
                    // item's own index, which no other item writes.
                    else if (ip.isOp(opStore)
                             && (self.gpuBytes(t) < self.gpuBytes(wt) || IRType.is(t, tyBool)))
                        {
                        IRValue* rv = (IRValue*)cRoot.get((Hashable*)vk);
                        IRInsn* re = (IRInsn*)def.get((Hashable*)String.withU32(rv.seq()));
                        if (re == (IRInsn*)0 || re.ops().count() != (u32)2
                            || !parOwnIndex((IROperand*)re.ops().get((u32)1), selfV, def, phiDef))
                            {
                            bad.set((Hashable*)ck, (Object*)ck);
                            why = String.withCString("it writes a field of an array of structs narrower than the word its GPU version writes, at an element another work item may write");
                            }
                        }
                    }
                }
            }
        // The captured pointers: their field in the object must be loaded
        // only, so the object's layout can say it points to words.
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            Array* all = new Array();
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) all.add(bb.phis().get(i));
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) all.add(bb.insns().get(i));
            if (bb.term() != (IRInsn*)0) all.add((Object*)bb.term());
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)all.get(i);
                for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(k);
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                        continue;
                    IRInsn* fa = (IRInsn*)def.get((Hashable*)String.withU32(o.val().seq()));
                    if (fa == (IRInsn*)0 || !fa.isOp(opFieldAddr) || fa.ops().count() != 2
                        || ((IROperand*)fa.ops().get((u32)0)).kind() != (u8)OPK_USE
                        || ((IROperand*)fa.ops().get((u32)0)).val() != selfV
                        || ((IROperand*)fa.ops().get((u32)1)).kind() != (u8)OPK_IMMI)
                        continue;
                    String* key = String.withFormat("b%ld", ((IROperand*)fa.ops().get((u32)1)).imm());
                    if (sty.get((Hashable*)key) == (Object*)0)
                        continue;
                    bool isBase = ip.res() != (IRValue*)0 && baseOf.get((Hashable*)String.withU32(ip.res().seq())) != (Object*)0;
                    if (!(k == 0 && ip.isOp(opLoad) && isBase))
                        bad.set((Hashable*)key, (Object*)key);
                    }
                }
            }
        if (_parFieldsOn && _mFieldReport == (Array*)0)
            _mFieldReport = parFieldReport(keys, sty, fuRead, fuWrite, fuWhole);
        // Whether the block uses an array of structs (a line of the report
        // each): only then is a sliced form worth trying (#146).
        if (slices == (String*)0)
            for (u32 q = (u32)0; q < keys.count(); q = q + (u32)1)
                {
                IRLayout* ql = self.mslLayoutOf((String*)sty.get((Hashable*)keys.get(q)));
                if (ql != (IRLayout*)0 && ql.size() != (u32)0)
                    _mStructsSeen = true;
                }
        // The slices (#146). As the reference.
        Array* sliceOffs = new Array();     // the slice fields' offsets in the object
        Array* sliceTys = new Array();      // and their types
        String* objT0 = self.mslPointee(selfV.ty());
        IRLayout* ol0 = objT0 != (String*)0 ? self.mslLayoutOf(objT0) : (IRLayout*)0;
        if (slices != (String*)0 && ol0 != (IRLayout*)0)
            {
            u32 bufs = (u32)0;
            for (u32 k = (u32)3; k < ol0.fieldCount(); k = k + (u32)1)
                {
                String* e = self.mslPointee(ol0.typeAt(k));
                if (e != (String*)0 && !IRType.isAgg(e) && self.irWidth(e) != (u32)0)
                    bufs = bufs + (u32)1;
                }
            u32 nextOff = (ol0.size() + (u32)7) & ~(u32)7;
            Map* plan = new Map();          // key -> offset -> [field index, type, read, written]
            for (u32 q = (u32)0; q < keys.count(); q = q + (u32)1)
                {
                String* key = (String*)keys.get(q);
                if (key.byteAt((u32)0) != (u8)'b' || bad.get((Hashable*)key) != (Object*)0 || fuWhole.get((Hashable*)key) != (Object*)0)
                    continue;
                Map* rd = (Map*)fuRead.get((Hashable*)key);
                Map* wr = (Map*)fuWrite.get((Hashable*)key);
                Map* used = new Map();
                bool ok = true;
                for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
                    {
                    Map* m = pass == (u32)0 ? rd : wr;
                    if (m == (Map*)0)
                        continue;
                    Array* ks = m.allKeys();
                    for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
                        {
                        String* t = (String*)((Array*)m.get((Hashable*)ks.get(i))).get((u32)1);
                        String* had = (String*)used.get((Hashable*)ks.get(i));
                        if (!self.parLeaf(t) || (had != (String*)0 && !had.equals(t)))
                            ok = false;
                        used.set((Hashable*)ks.get(i), (Object*)t);
                        }
                    }
                u32 ub = (u32)0;
                Array* uk = used.allKeys();
                for (u32 i = (u32)0; i < uk.count(); i = i + (u32)1)
                    ub = ub + self.gpuBytes((String*)used.get((Hashable*)uk.get(i)));
                IRLayout* sl = self.mslLayoutOf((String*)sty.get((Hashable*)key));
                u32 size = sl != (IRLayout*)0 ? sl.size() : (u32)0;
                if (!ok || used.count() == (u32)0 || ub >= size || bufs + used.count() > (u32)8)
                    continue;
                bufs = bufs + used.count();
                Map* kp = new Map();
                Array* offs = parSortedOffsets(used);
                u32 srcK = parDecimal(key.substringBytes((u32)1, key.byteLength() - (u32)1));
                for (u32 i = (u32)0; i < offs.count(); i = i + (u32)1)
                    {
                    String* ok2 = (String*)offs.get(i);
                    String* t = (String*)used.get((Hashable*)ok2);
                    u32 fi = ol0.fieldCount() + sliceOffs.count();
                    Array* e = new Array();
                    e.add((Object*)Number.with(fi));
                    e.add((Object*)t);
                    kp.set((Hashable*)ok2, (Object*)e);
                    sliceOffs.add((Object*)Number.with(nextOff));
                    sliceTys.add((Object*)parPtrRetyped(selfV.ty(), t));
                    nextOff = nextOff + (u32)8;
                    bool r = rd != (Map*)0 && rd.get((Hashable*)ok2) != (Object*)0;
                    bool w = wr != (Map*)0 && wr.get((Hashable*)ok2) != (Object*)0;
                    slices.append(String.withFormat(" slice=%u:%u:%u:%u:%u:%s", fi - (u32)3, srcK - (u32)3, size, parDecimal(ok2),
                                                    self.gpuBytes(t), r && w ? "rw" : r ? "r" : "w"));
                    }
                plan.set((Hashable*)key, (Object*)kp);
                }
            if (plan.count() > (u32)0)
                {
                slices.appendCString(" sliced");
                // Each base load of a sliced array: its slices' pointers loaded
                // beside it, from the object's new fields.
                Map* sliceOf = new Map();   // "<base seq>:<off>" -> the slice's pointer
                for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                    {
                    IRBlock* bb = (IRBlock*)f.blocks().get(b);
                    u32 i = (u32)0;
                    while (i < bb.insns().count())
                        {
                        IRInsn* ip = (IRInsn*)bb.insns().get(i);
                        String* bk = ip.res() != (IRValue*)0 ? (String*)baseOf.get((Hashable*)String.withU32(ip.res().seq())) : (String*)0;
                        Map* kp = bk != (String*)0 ? (Map*)plan.get((Hashable*)bk) : (Map*)0;
                        if (kp == (Map*)0 || !ip.isOp(opLoad) || ip.ops().count() < (u32)2)
                            {
                            i = i + (u32)1;
                            continue;
                            }
                        u32 at = i + (u32)1;
                        Array* offs = parSortedOffsets(kp);
                        for (u32 q = (u32)0; q < offs.count(); q = q + (u32)1)
                            {
                            Array* e = (Array*)kp.get((Hashable*)offs.get(q));
                            String* pt = parPtrRetyped(selfV.ty(), (String*)e.get((u32)1));
                            IRValue* fav = new IRValue(parPtrRetyped(selfV.ty(), pt));
                            IRValue* spv = new IRValue(pt);
                            IRInsn* fa = IRInsn.with(String.withCString("FieldAddr"));
                            fa.add(IROperand.useVal(selfV));
                            fa.add(IROperand.immI((i64)((Number*)e.get((u32)0)).asU32(), String.withCString("U32")));
                            fa.setRes(fav);
                            bb.insns().insert(at, (Object*)fa);
                            at = at + (u32)1;
                            IRInsn* ld = IRInsn.with(String.withCString("Load"));
                            ld.add(IROperand.useVal(fav));
                            ld.add(ip.ops().get((u32)1));
                            ld.setRes(spv);
                            bb.insns().insert(at, (Object*)ld);
                            at = at + (u32)1;
                            String* sk = String.withU32(ip.res().seq());
                            sk.appendCString(":");
                            sk.append((String*)offs.get(q));
                            sliceOf.set((Hashable*)sk, (Object*)spv);
                            }
                        i = at;
                        }
                    }
                // Each access through a sliced array's field: through its slice.
                for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                    {
                    IRBlock* bb = (IRBlock*)f.blocks().get(b);
                    u32 i = (u32)0;
                    while (i < bb.insns().count())
                        {
                        IRInsn* ip = (IRInsn*)bb.insns().get(i);
                        if (!(ip.isOp(opLoad) || (ip.isOp(opStore) && ip.ops().count() >= (u32)2)))
                            {
                            i = i + (u32)1;
                            continue;
                            }
                        IROperand* a = (IROperand*)ip.ops().get((u32)0);
                        String* ak2 = a.kind() == (u8)OPK_USE && a.val() != (IRValue*)0 ? String.withU32(a.val().seq()) : (String*)0;
                        String* lk2 = ak2 != (String*)0 ? (String*)cKey.get((Hashable*)ak2) : (String*)0;
                        if (lk2 == (String*)0 || plan.get((Hashable*)lk2) == (Object*)0 || (IRValue*)cRoot.get((Hashable*)ak2) == a.val())
                            {
                            i = i + (u32)1;
                            continue;
                            }
                        IRValue* rv = (IRValue*)cRoot.get((Hashable*)ak2);
                        IRInsn* re = (IRInsn*)def.get((Hashable*)String.withU32(rv.seq()));
                        IRValue* spv = (IRValue*)0;
                        if (re != (IRInsn*)0 && re.ops().count() == (u32)2)
                            {
                            String* sk = String.withU32(((IROperand*)re.ops().get((u32)0)).val().seq());
                            sk.appendCString(":");
                            sk.append(String.withU32(((Number*)cOff.get((Hashable*)ak2)).asU32()));
                            spv = (IRValue*)sliceOf.get((Hashable*)sk);
                            }
                        if (spv == (IRValue*)0)
                            {
                            i = i + (u32)1;
                            continue;
                            }
                        IRValue* eav = new IRValue(spv.ty());
                        IRInsn* ea = IRInsn.with(String.withCString("ElementAddr"));
                        ea.add(IROperand.useVal(spv));
                        ea.add(re.ops().get((u32)1));
                        ea.setRes(eav);
                        bb.insns().insert(i, (Object*)ea);
                        i = i + (u32)1;
                        ip.ops().set((u32)0, (Object*)IROperand.useVal(eav));
                        i = i + (u32)1;
                        }
                    }
                // What the sliced arrays' addresses were is dead now: dropped,
                // a base load's memory token handed on to its users.
                bool more = true;
                while (more)
                    {
                    more = false;
                    Map* usedIds = new Map();
                    for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                        {
                        IRBlock* bb = (IRBlock*)f.blocks().get(b);
                        Array* all = new Array();
                        for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1) all.add(bb.phis().get(i));
                        for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) all.add(bb.insns().get(i));
                        if (bb.term() != (IRInsn*)0) all.add((Object*)bb.term());
                        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                            {
                            IRInsn* ip = (IRInsn*)all.get(i);
                            for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
                                {
                                IROperand* o = (IROperand*)ip.ops().get(k);
                                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                                    usedIds.set((Hashable*)String.withU32(o.val().seq()), (Object*)o);
                                }
                            }
                        }
                    for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
                        {
                        IRBlock* bb = (IRBlock*)f.blocks().get(b);
                        u32 i = bb.insns().count();
                        while (i > (u32)0)
                            {
                            i = i - (u32)1;
                            IRInsn* ip = (IRInsn*)bb.insns().get(i);
                            if (ip.res() == (IRValue*)0)
                                continue;
                            String* rk2 = String.withU32(ip.res().seq());
                            String* k2 = (String*)baseOf.get((Hashable*)rk2);
                            if (k2 == (String*)0)
                                k2 = (String*)cKey.get((Hashable*)rk2);
                            if (k2 == (String*)0 || plan.get((Hashable*)k2) == (Object*)0 || usedIds.get((Hashable*)rk2) != (Object*)0)
                                continue;
                            if (ip.memRes() != (IRValue*)0 && ip.ops().count() >= (u32)2)
                                parReplaceUses(f, ip.memRes(), (IROperand*)ip.ops().get((u32)1));
                            bb.insns().removeAt(i);
                            more = true;
                            }
                        }
                    }
                Array* pk = plan.allKeys();
                for (u32 q = (u32)0; q < pk.count(); q = q + (u32)1)
                    bad.set((Hashable*)pk.get(q), pk.get(q));   // the word rewrite leaves them be
                }
            }
        bool any = false;
        for (u32 q = (u32)0; q < keys.count(); q = q + (u32)1)
            if (bad.get((Hashable*)keys.get(q)) == (Object*)0)
                any = true;
        if (!any && sliceOffs.count() == (u32)0)
            return why;
        // The rewrite.
        Map* fieldRetyped = new Map();  // captured field k -> its new pointer type
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            u32 i = (u32)0;
            while (i < bb.insns().count())
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                IRValue* r = ip.res();
                u16 oc = ip.opc();
                IROperand* o0 = ip.ops().count() > (u32)0 ? (IROperand*)ip.ops().get((u32)0) : (IROperand*)0;
                String* rk = r != (IRValue*)0 ? String.withU32(r.seq()) : (String*)0;
                String* bk = rk != (String*)0 ? (String*)baseOf.get((Hashable*)rk) : (String*)0;
                String* ck = rk != (String*)0 ? (String*)cKey.get((Hashable*)rk) : (String*)0;
                // A load or store through a field's address.
                String* ak = o0 != (IROperand*)0 && o0.kind() == (u8)OPK_USE && o0.val() != (IRValue*)0
                             ? String.withU32(o0.val().seq()) : (String*)0;
                String* lk = ak != (String*)0 ? (String*)cKey.get((Hashable*)ak) : (String*)0;
                if (lk != (String*)0 && bad.get((Hashable*)lk) == (Object*)0
                    && (oc == opLoad || oc == opStore))
                    {
                    i = parWordAccess(bb, i, ip, (String*)cTy.get((Hashable*)ak), ((Number*)cOff.get((Hashable*)ak)).asU32(),
                                      self.parWordOf((String*)sty.get((Hashable*)lk)), (IRValue*)cRoot.get((Hashable*)ak));
                    continue;
                    }
                if (bk != (String*)0 && bad.get((Hashable*)bk) == (Object*)0)
                    {
                    String* wt = self.parWordOf((String*)sty.get((Hashable*)bk));
                    String* pt = parPtrRetyped(r.ty(), wt);
                    r.setTy(pt);
                    if (oc == opLoad)
                        {
                        // Its field in the object points to words now.
                        IRInsn* fa = (IRInsn*)def.get((Hashable*)ak);
                        fa.res().setTy(parPtrRetyped(fa.res().ty(), pt));
                        fieldRetyped.set((Hashable*)String.withI64(((IROperand*)fa.ops().get((u32)1)).imm()), (Object*)pt);
                        }
                    i = i + (u32)1;
                    continue;
                    }
                if (ck == (String*)0 || bad.get((Hashable*)ck) != (Object*)0)
                    {
                    i = i + (u32)1;
                    continue;
                    }
                String* wt = self.parWordOf((String*)sty.get((Hashable*)ck));
                String* pt = parPtrRetyped(r.ty(), wt);
                IRValue* root = (IRValue*)cRoot.get((Hashable*)rk);
                if (root == r)
                    {
                    // [i] of the struct: [i * (size / word)] of the word.
                    IRLayout* sl = self.mslLayoutOf((String*)sty.get((Hashable*)ck));
                    u32 n = sl.size() / self.gpuBytes(wt);
                    IROperand* io = (IROperand*)ip.ops().get((u32)1);
                    IROperand* scaled = (IROperand*)0;
                    if (io.kind() == (u8)OPK_IMMI)
                        scaled = IROperand.immI(io.imm() * (i64)n, io.ty());
                    else if (io.kind() == (u8)OPK_USE && io.val() != (IRValue*)0)
                        {
                        IRValue* mv = new IRValue(io.val().ty());
                        IRInsn* mul = IRInsn.with(String.withCString("Mul"));
                        mul.add(IROperand.useVal(io.val()));
                        mul.add(IROperand.immI((i64)n, io.val().ty()));
                        mul.setRes(mv);
                        bb.insns().insert(i, (Object*)mul);
                        i = i + (u32)1;
                        scaled = IROperand.useVal(mv);
                        }
                    if (scaled != (IROperand*)0)
                        ip.ops().set((u32)1, (Object*)scaled);
                    r.setTy(pt);
                    }
                else
                    {
                    // A field: the word it starts in.
                    u32 off = ((Number*)cOff.get((Hashable*)rk)).asU32();
                    IRInsn* ea = IRInsn.with(String.withCString("ElementAddr"));
                    ea.add(IROperand.useVal(root));
                    ea.add(IROperand.immI((i64)(off / self.gpuBytes(wt)), String.withCString("U32")));
                    ea.setRes(r);
                    r.setTy(pt);
                    bb.insns().set(i, (Object*)ea);
                    }
                i = i + (u32)1;
                }
            }
        // The object's layout, in this copy: each captured pointer's field
        // points to words, and the slices' fields follow the others.
        if (fieldRetyped.count() == (u32)0 && sliceOffs.count() == (u32)0)
            return why;
        String* objT = self.mslPointee(selfV.ty());
        IRLayout* ol = self.mslLayoutOf(objT);
        if (ol == (IRLayout*)0)
            return why;
        u32 nsize = sliceOffs.count() > (u32)0 ? ((Number*)sliceOffs.get(sliceOffs.count() - (u32)1)).asU32() + (u32)8 : ol.size();
        IRLayout* nl = IRLayout.with(nsize, (u32)1);
        for (u32 k = (u32)0; k < ol.fieldCount(); k = k + (u32)1)
            {
            String* nt = (String*)fieldRetyped.get((Hashable*)String.withI64((i64)k));
            nl.addField(ol.offsetAt(k), nt != (String*)0 ? nt : ol.typeAt(k));
            }
        for (u32 k = (u32)0; k < sliceOffs.count(); k = k + (u32)1)
            nl.addField(((Number*)sliceOffs.get(k)).asU32(), (String*)sliceTys.get(k));
        _m.layouts().add((Object*)nl);
        selfV.setTy(parPtrRetyped(selfV.ty(), String.withFormat("Agg(%u)", _m.layouts().count() - (u32)1)));
        return why;
        }

    // Whether an element index is the work item's own: the block's loop
    // counter, from lo (field 1 of the block's object) and stepping up by a
    // constant, so no two items reach the same element.
    final bool parOwnIndex(IROperand* o, IRValue* selfV, Map* def, Map* phiDef)
        {
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
            return false;
        IRValue* v = parStripExt(o.val(), def);
        IRInsn* phi = (IRInsn*)phiDef.get((Hashable*)String.withU32(v.seq()));
        if (phi == (IRInsn*)0)
            return false;
        u32 uses = (u32)0;
        for (u32 k = (u32)0; k < phi.ops().count(); k = k + (u32)1)
            {
            IROperand* po = (IROperand*)phi.ops().get(k);
            if (po.kind() != (u8)OPK_USE || po.val() == (IRValue*)0)
                continue;
            uses = uses + (u32)1;
            IRValue* x = parStripExt(po.val(), def);
            IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(x.seq()));
            if (d == (IRInsn*)0)
                return false;
            if (d.isOp(opLoad) && ((IROperand*)d.ops().get(0)).kind() == OPK_USE)
                {
                IRInsn* fa = (IRInsn*)def.get((Hashable*)String.withU32(((IROperand*)d.ops().get((u32)0)).val().seq()));
                if (fa != (IRInsn*)0 && fa.isOp(opFieldAddr) && fa.ops().count() == 2
                    && ((IROperand*)fa.ops().get((u32)0)).kind() == (u8)OPK_USE && ((IROperand*)fa.ops().get((u32)0)).val() == selfV
                    && ((IROperand*)fa.ops().get((u32)1)).kind() == (u8)OPK_IMMI && ((IROperand*)fa.ops().get((u32)1)).imm() == (i64)1)
                    continue;
                return false;
                }
            if (!d.isOp(opAdd) || d.ops().count() != 2)
                return false;
            IROperand* a0 = (IROperand*)d.ops().get((u32)0);
            IROperand* a1 = (IROperand*)d.ops().get((u32)1);
            bool step = (a0.kind() == (u8)OPK_USE && a0.val() == v && parPositive(a1, def))
                        || (a1.kind() == (u8)OPK_USE && a1.val() == v && parPositive(a0, def));
            if (!step)
                return false;
            }
        return uses > (u32)0;
        }

    // v without the extensions and truncations around it.
    final IRValue* parStripExt(IRValue* v, Map* def)
        {
        for (u32 n = (u32)0; n < (u32)4; n = n + (u32)1)
            {
            IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(v.seq()));
            if (d == (IRInsn*)0 || d.ops().count() != (u32)1 || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_USE
                || !(d.isOp(opZExt) || d.isOp(opSExt) || d.isOp(opTrunc)))
                return v;
            v = ((IROperand*)d.ops().get((u32)0)).val();
            }
        return v;
        }

    // A constant above zero (an immediate, or a Const, extended maybe).
    final bool parPositive(IROperand* o, Map* def)
        {
        if (o.kind() == (u8)OPK_IMMI)
            return o.imm() > (i64)0;
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
            return false;
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(parStripExt(o.val(), def).seq()));
        return d != (IRInsn*)0 && d.isOp(opConst) && d.ops().count() == 1
               && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_IMMI && ((IROperand*)d.ops().get((u32)0)).imm() > (i64)0;
        }

    // Whether a word of type wt holds a field of type t at byte offset off:
    // a number on its own alignment, within one word, or an 8-byte one in
    // two 32-bit words.
    final bool parWordHolds(String* wt, String* t, u32 off)
        {
        if (!self.parLeaf(t))
            return false;
        u32 w = self.gpuBytes(t);
        u32 ww = self.gpuBytes(wt);
        if (off % w != (u32)0)
            return false;
        if (w <= ww)
            return off % ww + w <= ww;
        return w == (u32)8 && ww == (u32)4;
        }

    // A load or store at insns[i] of a field of type t, `off` bytes into the
    // element at `root`, through words of type wt: the instructions that do
    // it in words. The index after them.
    final u32 parWordAccess(IRBlock* bb, u32 i, IRInsn* ip, String* t, u32 off, String* wt, IRValue* root)
        {
        u32 w = self.gpuBytes(t);
        u32 ww = self.gpuBytes(wt);
        bool load = ip.isOp(opLoad);
        if (w == ww && !IRType.is(t, tyBool))
            {
            if (t.equals(wt))
                return i + (u32)1;
            // Reinterpreted: read the word and cast it, cast before writing.
            if (load)
                {
                IRValue* orig = ip.res();
                IRValue* word = new IRValue(wt);
                ip.setRes(word);
                bb.insns().insert(i + (u32)1, (Object*)parWordOp("Bitcast", orig, IROperand.useVal(word), (IROperand*)0));
                return i + (u32)2;
                }
            IROperand* v = parWordValue(bb, &i, (IROperand*)ip.ops().get((u32)1), t);
            IRValue* word = new IRValue(wt);
            bb.insns().insert(i, (Object*)parWordOp("Bitcast", word, v, (IROperand*)0));
            ip.ops().set((u32)1, (Object*)IROperand.useVal(word));
            return i + (u32)2;
            }
        IROperand* addr = (IROperand*)ip.ops().get((u32)0);
        IROperand* memIn = (IROperand*)ip.ops().get(load ? (u32)1 : (u32)2);
        if (w == (u32)8)
            {
            // Two 32-bit words, the low one first.
            IRValue* a2 = new IRValue(parPtrRetyped(addr.val().ty(), String.withCString("U32")));
            IRInsn* ea = IRInsn.with(String.withCString("ElementAddr"));
            ea.add(IROperand.useVal(root));
            ea.add(IROperand.immI((i64)(off / (u32)4 + (u32)1), String.withCString("U32")));
            ea.setRes(a2);
            bb.insns().insert(i, (Object*)ea);
            i = i + (u32)1;
            IRValue* m1 = new IRValue(String.withCString("Mem"));
            if (load)
                {
                IRValue* orig = ip.res();
                IRValue* lo = new IRValue(String.withCString("U32"));
                IRInsn* l1 = IRInsn.with(String.withCString("Load"));
                l1.add(addr);
                l1.add(memIn);
                l1.setRes(lo);
                l1.setMemRes(m1);
                bb.insns().insert(i, (Object*)l1);
                i = i + (u32)1;
                IRValue* hi = new IRValue(String.withCString("U32"));
                ip.ops().set((u32)0, (Object*)IROperand.useVal(a2));
                ip.ops().set((u32)1, (Object*)IROperand.useVal(m1));
                ip.setRes(hi);
                i = i + (u32)1;
                IRValue* zl = new IRValue(String.withCString("U64"));
                IRValue* zh = new IRValue(String.withCString("U64"));
                IRValue* sh = new IRValue(String.withCString("U64"));
                IRValue* both = IRType.is(t, tyU64) ? orig : new IRValue(String.withCString("U64"));
                bb.insns().insert(i, (Object*)parWordOp("ZExt", zl, IROperand.useVal(lo), (IROperand*)0));
                bb.insns().insert(i + (u32)1, (Object*)parWordOp("ZExt", zh, IROperand.useVal(hi), (IROperand*)0));
                bb.insns().insert(i + (u32)2, (Object*)parWordOp("Shl", sh, IROperand.useVal(zh), IROperand.immI((i64)32, String.withCString("U64"))));
                bb.insns().insert(i + (u32)3, (Object*)parWordOp("Or", both, IROperand.useVal(zl), IROperand.useVal(sh)));
                i = i + (u32)4;
                if (both != orig)
                    {
                    bb.insns().insert(i, (Object*)parWordOp("Bitcast", orig, IROperand.useVal(both), (IROperand*)0));
                    i = i + (u32)1;
                    }
                return i;
                }
            IROperand* v = parWordValue(bb, &i, (IROperand*)ip.ops().get((u32)1), t);
            if (!IRType.is(t, tyU64))
                {
                IRValue* u = new IRValue(String.withCString("U64"));
                bb.insns().insert(i, (Object*)parWordOp("Bitcast", u, v, (IROperand*)0));
                i = i + (u32)1;
                v = IROperand.useVal(u);
                }
            IRValue* lo = new IRValue(String.withCString("U32"));
            IRValue* s = new IRValue(String.withCString("U64"));
            IRValue* hi = new IRValue(String.withCString("U32"));
            bb.insns().insert(i, (Object*)parWordOp("Trunc", lo, v, (IROperand*)0));
            bb.insns().insert(i + (u32)1, (Object*)parWordOp("LShr", s, v, IROperand.immI((i64)32, String.withCString("U64"))));
            bb.insns().insert(i + (u32)2, (Object*)parWordOp("Trunc", hi, IROperand.useVal(s), (IROperand*)0));
            i = i + (u32)3;
            IRInsn* s1 = IRInsn.with(String.withCString("Store"));
            s1.add(addr);
            s1.add(IROperand.useVal(lo));
            s1.add(memIn);
            s1.setMemRes(m1);
            bb.insns().insert(i, (Object*)s1);
            i = i + (u32)1;
            ip.ops().set((u32)0, (Object*)IROperand.useVal(a2));
            ip.ops().set((u32)1, (Object*)IROperand.useVal(hi));
            ip.ops().set((u32)2, (Object*)IROperand.useVal(m1));
            return i + (u32)1;
            }
        // A narrower field: its bits in the word.
        u32 shift = (off % ww) * (u32)8;
        i64 mask = ((i64)1 << (i64)(w * (u32)8)) - (i64)1;
        if (load)
            {
            IRValue* orig = ip.res();
            IRValue* word = new IRValue(wt);
            ip.setRes(word);
            i = i + (u32)1;
            IROperand* x = IROperand.useVal(word);
            if (shift != (u32)0)
                {
                IRValue* sv = new IRValue(wt);
                bb.insns().insert(i, (Object*)parWordOp("LShr", sv, x, IROperand.immI((i64)shift, wt)));
                i = i + (u32)1;
                x = IROperand.useVal(sv);
                }
            if (IRType.is(t, tyBool))
                {
                IRValue* bv = new IRValue(wt);
                bb.insns().insert(i, (Object*)parWordOp("And", bv, x, IROperand.immI(mask, wt)));
                IRInsn* ne = parWordOp("ICmp", orig, IROperand.useVal(bv), IROperand.immI((i64)0, wt));
                ne.setPred(String.withCString("NE"));
                bb.insns().insert(i + (u32)1, (Object*)ne);
                return i + (u32)2;
                }
            bb.insns().insert(i, (Object*)parWordOp("Trunc", orig, x, (IROperand*)0));
            return i + (u32)1;
            }
        // Written back into its word with the other bytes kept.
        IROperand* v = parWordValue(bb, &i, (IROperand*)ip.ops().get((u32)1), t);
        IRValue* m1 = new IRValue(String.withCString("Mem"));
        IRValue* old = new IRValue(wt);
        IRInsn* l1 = IRInsn.with(String.withCString("Load"));
        l1.add(addr);
        l1.add(memIn);
        l1.setRes(old);
        l1.setMemRes(m1);
        IRValue* z = new IRValue(wt);
        IRValue* zm = new IRValue(wt);
        IRValue* kept = new IRValue(wt);
        IRValue* nw = new IRValue(wt);
        bb.insns().insert(i, (Object*)l1);
        bb.insns().insert(i + (u32)1, (Object*)parWordOp("ZExt", z, v, (IROperand*)0));
        bb.insns().insert(i + (u32)2, (Object*)parWordOp("And", zm, IROperand.useVal(z), IROperand.immI(mask, wt)));
        i = i + (u32)3;
        IROperand* bits = IROperand.useVal(zm);
        if (shift != (u32)0)
            {
            IRValue* sv = new IRValue(wt);
            bb.insns().insert(i, (Object*)parWordOp("Shl", sv, bits, IROperand.immI((i64)shift, wt)));
            i = i + (u32)1;
            bits = IROperand.useVal(sv);
            }
        i64 wmask = ww == (u32)4 ? (i64)0xFFFFFFFF : ((i64)1 << (i64)(ww * (u32)8)) - (i64)1;
        bb.insns().insert(i, (Object*)parWordOp("And", kept, IROperand.useVal(old), IROperand.immI(wmask ^ (mask << (i64)shift), wt)));
        bb.insns().insert(i + (u32)1, (Object*)parWordOp("Or", nw, IROperand.useVal(kept), bits));
        i = i + (u32)2;
        ip.ops().set((u32)1, (Object*)IROperand.useVal(nw));
        ip.ops().set((u32)2, (Object*)IROperand.useVal(m1));
        return i + (u32)1;
        }

    // An instruction `res = op a[, b]`.
    final IRInsn* parWordOp(string op, IRValue* res, IROperand* a, IROperand* b)
        {
        IRInsn* n = IRInsn.with(String.withCString(op));
        n.add(a);
        if (b != (IROperand*)0)
            n.add(b);
        n.setRes(res);
        return n;
        }

    // A stored value as a value of type t: a constant gets its own Const
    // before insns[*at].
    final IROperand* parWordValue(IRBlock* bb, u32* at, IROperand* v, String* t)
        {
        if (v.kind() == (u8)OPK_USE)
            return v;
        IRValue* c = new IRValue(t);
        bb.insns().insert(*at, (Object*)parWordOp("Const", c, v, (IROperand*)0));
        *at = *at + (u32)1;
        return IROperand.useVal(c);
        }

    // Ptr(T, space) as Ptr(ft, space).
    final String* parPtrRetyped(String* t, String* ft)
        {
        String* inner = self.mslPointee(t);
        String* s = String.withCString("Ptr(");
        s.append(ft);
        s.append(t.substringFromByte((u32)4 + inner.byteLength()));
        return s;
        }

    // One block's kernels, printed and written into its placeholder: every
    // block of the parser's (parFillSources), and each the IR outliner makes
    // after lowering (parFillOutlined).
    final void parFillBlock(IRFunc* f, IRFunc* kf, IRModule* kmod)
        {
        String* n = f.name().substringBytes((u32)8, f.name().byteLength() - (u32)12);
        String* tag = String.withCString("__XC_PAR_MSL_");
        tag.append(n);
        tag.appendCString("__");
        // Which placeholder the block has says whether its goal is speed.
        String* fastTag = String.withCString("__XC_PAR_FAST_");
        fastTag.append(n);
        fastTag.appendCString("__");
        _mFast = false;
        for (u32 j = (u32)0; j < _m.syms().count(); j = j + (u32)1)
            if (parSymHasPrefix((IRSymbol*)_m.syms().get(j), fastTag))
                _mFast = true;
        if (_mFast) tag = fastTag;
        bool speedGoal = _mFast;
        // A block that computes in a pack rounds each operation to it, its
        // goal speed or not (as on the CPU): its kernels take the precise
        // forms of the float operations (correctly rounded division, no
        // flushing), which that one rounding relies on. As the reference.
        if (_mFast && parUsesFloatPack(f, new Map()))
            _mFast = false;
        _mSubn = parPackKeepsSubnormals(f, new Map());
        // The block's reductions, after the tag: `<field>=<op>;` each (bug 645).
        _mRedOps = (Map*)0;
        _mConst = new Map();
        _mArrRed = new Map();
        _mGridW = (i64)0;
        _mGridH = (i64)0;
        for (u32 j = (u32)0; j < _m.syms().count(); j = j + (u32)1)
            {
            IRSymbol* ls = (IRSymbol*)_m.syms().get(j);
            if (!parSymHasPrefix(ls, tag))
                continue;
            u32 end = ls.bytes().count();
            while (end > tag.byteLength() && ((Number*)ls.bytes().get(end - (u32)1)).asU32() == (u32)0)
                end = end - (u32)1;
            if (end <= tag.byteLength())
                continue;
            _mRedOps = new Map();
            String* key = new String();
            String* val = new String();
            bool inVal = false;
            for (u32 q = tag.byteLength(); q < end; q = q + (u32)1)
                {
                u8 c = (u8)((Number*)ls.bytes().get(q)).asU32();
                if (c == (u8)';')
                    {
                    if (key.byteLength() > (u32)0 && inVal && key.equals(String.withCString("gw")))
                        _mGridW = parWordI64(val);
                    else if (key.byteLength() > (u32)0 && inVal && key.equals(String.withCString("gh")))
                        _mGridH = parWordI64(val);
                    // `a<field>=<op>`: an array reduction, not a scalar one.
                    else if (key.byteLength() > (u32)1 && inVal && key.byteAt((u32)0) == (u8)'a')
                        _mArrRed.set((Hashable*)key.substringFromByte((u32)1), (Object*)val);
                    else if (key.byteLength() > (u32)0 && inVal)
                        _mRedOps.set((Hashable*)key, (Object*)val);
                    // `c<field>`: a :constant capture (storage hints).
                    else if (key.byteLength() > (u32)1 && !inVal && key.byteAt((u32)0) == (u8)'c')
                        _mConst.set((Hashable*)key.substringFromByte((u32)1), (Object*)String.withCString("1"));
                    key = new String();
                    val = new String();
                    inVal = false;
                    }
                else if (c == (u8)'=' && !inVal)
                    inVal = true;
                else if (inVal)
                    val.appendByte(c);
                else
                    key.appendByte(c);
                }
            }
        // The buffers' footprints, as words on the header line every
        // printer writes (step 1 of par-tiles-and-devices.md).
        _parExtraMeta = parFootprintWords(f, parIvarNames(f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4)));
        _parExtraMeta.append(parCostWords(f));
        _parExtraMeta.append(parGuardWords(f, (Array*)_parGuards.get((Hashable*)f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4))));
        // xgrid=<K>: the kernel walks the rows' elements (parGridRewrite, #16).
        Number* xg = (Number*)_parXGrid.get((Hashable*)f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4));
        if (xg != (Number*)0)
            _parExtraMeta.appendFormat(" xgrid=%ld", xg.asI64());
        // arrw=<offset>:<bytes><s|u>: an array reduction over narrow elements
        // whose kernel works on a 32-bit copy (parNarrowArrays, #143 3f).
        String* aw = (String*)_parArrW.get((Hashable*)f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4));
        if (aw != (String*)0)
            _parExtraMeta.append(parArrWWords(f, aw));
        _parExtraMeta.append(parMergeWords(f));
        _parExtraMeta.append(parPackWords(f));
        _parExtraMeta.append(ParMMScan.words(self, f));
        // A block writing f4 arrays: the parity its threads' first items
        // take. As the reference.
        Object* mp = _parPairs != (Map*)0 ? _parPairs.get((Hashable*)f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4)) : (Object*)0;
        if (mp != (Object*)0 && ((Number*)mp).asU32() < (u32)2)
            {
            _parExtraMeta.appendCString(" pairs=");
            _parExtraMeta.append(String.withU32(((Number*)mp).asU32()));
            }
        String* msl = (String*)0;
        // A SPIR-V module is bytes (it holds NULs): it goes in as they are.
        Array* kernelBytes = (Array*)0;
        // The forms this target asked for (every one under
        // -fpar-kernels=all, so a worker on another machine finds its
        // own: ParRemote.xc), in a fixed order — the MSL, PTX and WGSL
        // text sections, each ended by a NUL with the next on a 4-byte
        // boundary, and the SPIR-V module last. Each header names its
        // kind, and a runtime finds its section by that
        // (ParDevice.sectionOf). A block with no form at all stays on the
        // CPU, with the first printer's reason. As the reference.
        String* mslWhy = (String*)0;
        String* ptxWhy = (String*)0;
        String* wgslWhy = (String*)0;
        String* spvWhy = (String*)0;
        // A demoted auto block gets the serial marker instead of a kernel:
        // Par.run then runs it on one thread, and no GPU sees it.
        String* fcls = f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4);
        // The optimised kernel can name a global the block cannot locate (a
        // helper's, inlined): the plain one then speaks for the block, and
        // its helper says why it stays on the CPU. As the reference.
        IRFunc* kfUse = kf;
        if (kf != (IRFunc*)0 && kmod != (IRModule*)0 && parUnlocatedGlobal(kmod, _m, kf, fcls) != (String*)0)
            kfUse = (IRFunc*)0;
        // A block with tensors has a form only from the kernel module, each
        // tensor's elements marked `tz=<ivar>` (the reference explains).
        bool touches = parTouchesTensor(f, new Map());
        Object* tok = _ptfOK != (Map*)0 ? _ptfOK.get((Hashable*)f.name()) : (Object*)0;
        bool tensorK = touches && kfUse != (IRFunc*)0 && kmod != (IRModule*)0 && tok != (Object*)0
            && ((String*)tok).equals(String.withCString("1"));
        _parKOnly = tensorK;
        if (tensorK)
            {
            // In field order: the map was filled in it (insertion order).
            Map* tm = (Map*)_ptfMap.get((Hashable*)f.name());
            Array* keys = tm.allKeys();
            for (u32 q = (u32)0; q < keys.count(); q = q + (u32)1)
                {
                _parExtraMeta.appendCString(" tz=");
                _parExtraMeta.append(String.withI64(((Number*)tm.get((Hashable*)keys.get(q))).asI64() - (i64)3));
                }
            }
        bool serialBlock = _parSerial != (Set*)0 && _parSerial.contains((Hashable*)fcls);
        // A global its run could not locate: no form at all, and that reason.
        String* lost = serialBlock ? (String*)0 : parUnlocatedGlobal(_m, _m, f, fcls);
        String* lostWhy = (String*)0;
        if (lost != (String*)0)
            {
            lostWhy = String.withCString("it uses the global ");
            lostWhy.append(self.parShown(lost));
            }
        // An array reduction has a form for every GPU (its atomics, in
        // mslArrStore, ptxArrStore, spvArrStore and wgArrStore, #143). As the
        // reference.
        bool arrRed = !serialBlock && lost == (String*)0 && _mArrRed.count() > (u32)0;
        String* arrWhy = arrRed ? String.withCString("it has an array reduction (:reduce(op a[])), which has no GPU version yet") : (String*)0;
        // A pass of a :scan block has its kernels like any block (#273): its
        // chunks own disjoint slices or items. As the reference.
        // A block writing f4 array elements whose writes could not be placed
        // (`pairs=2`, it runs on one thread) has no form: a kernel's threads
        // would rewrite bytes they share. Any other f4 block has: its threads
        // own whole bytes. As the reference.
        Object* fp4 = _parPairs != (Map*)0 ? _parPairs.get((Hashable*)fcls) : (Object*)0;
        if (!serialBlock && lost == (String*)0 && !arrRed && fp4 != (Object*)0 && ((Number*)fp4).asU32() == (u32)2)
            lostWhy = String.withCString("it writes f4 array elements, two to a byte, at places its work items cannot keep to whole bytes");
        // A block that uses a tensor its kernel could not take as buffers
        // and scalars has no form, nor one that writes f4 tensor elements.
        // As the reference.
        bool tensorF4 = touches && parWritesF4Tensor(f);
        if (lostWhy == (String*)0 && !serialBlock && lost == (String*)0 && !arrRed && touches && (!tensorK || tensorF4))
            lostWhy = String.withCString(tensorF4
                ? "it writes f4 tensor elements, two to a byte, which its GPU threads cannot keep to whole bytes"
                : "it uses a tensor other than by its elements (passed to a call, or its shape read), which GPU kernels do not take");
        // A tensor expression's kernel that calls sin, cos, tan or atan keeps
        // the CPU unless its goal is speed (the reference explains).
        Set* tfr = Node.parFresh(fcls);
        bool tensorKernel = tfr != (Set*)0 && tfr.contains((Hashable*)String.withCString("*"));
        if (lostWhy == (String*)0 && !serialBlock && lost == (String*)0 && !arrRed && tensorKernel && !speedGoal)
            {
            String* tn = parTranscendentalIn(f);
            if (tn != (String*)0)
                {
                lostWhy = String.withCString("it calls ");
                lostWhy.append(tn);
                lostWhy.appendCString(", whose GPU versions differ from the CPU's, and its goal is accuracy");
                }
            }
        // A pure library function has no GPU version: the block keeps the CPU
        // (#1589).
        if (lostWhy == (String*)0 && !serialBlock && lost == (String*)0 && !arrRed)
            {
            String* lib = parLibraryCall(f, new Map());
            if (lib != (String*)0)
                {
                lostWhy = String.withCString("it calls '");
                lostWhy.append(self.parShown(lib));
                lostWhy.appendCString("' from a library, whose code has no GPU version");
                }
            }
        // A block that holds a secret (#1605) has no GPU form: a secret is
        // never copied to a device. An array reduction's forms too. As the
        // reference.
        if (lostWhy == (String*)0 && !serialBlock)
            {
            Node* sd = (Node*)_classDecls.get((Hashable*)fcls);
            if (sd != (Node*)0 && sd.hasSrc((u32)SRC_SECRET))
                lostWhy = String.withCString("it holds a secret, and a secret is never copied to a device");
            }
        bool noForms = serialBlock || lostWhy != (String*)0;
        _mWhy = lostWhy;
        String* mslText = _parMetal && !noForms ? parMslK(f, kfUse, kmod) : (String*)0;
        mslWhy = _mWhy;
        _mMslWhy = mslWhy;
        _mWhy = lostWhy;
        String* ptx = _parPTX && !noForms ? parPtxK(f, kfUse, kmod) : (String*)0;
        ptxWhy = _mWhy;
        _mWhy = lostWhy;
        String* wgsl = _parWGSL && !noForms ? parWgslK(f, kfUse, kmod) : (String*)0;
        wgslWhy = _mWhy;
        _mWhy = lostWhy;
        Array* spv = _parSPIRV && !noForms ? parSpirvK(f, kfUse, kmod) : (Array*)0;
        spvWhy = _mWhy;
        _parKOnly = false;
        // The variant of each form there is (`trips=<n>` on its header line),
        // printed from the variant copy with no fallback. As the reference.
        IRFunc* kvf = noForms || tensorK || _kvFns == (Map*)0 ? (IRFunc*)0 : (IRFunc*)_kvFns.get((Hashable*)f.name());
        String* vmsl = (String*)0;
        String* vptx = (String*)0;
        String* vwgsl = (String*)0;
        Array* vspv = (Array*)0;
        if (kvf != (IRFunc*)0)
            {
            String* meta = _parExtraMeta;
            String* vmeta = String.withString(meta);
            vmeta.appendFormat(" trips=%ld", (i64)_kvTrips);
            _parExtraMeta = vmeta;
            String* keepWhy = _mWhy;
            IRModule* sm = _m;
            _m = _kvMod;
            if (mslText != (String*)0)
                vmsl = self.parMsl(kvf);
            if (ptx != (String*)0)
                vptx = self.parPtx(kvf);
            if (wgsl != (String*)0)
                vwgsl = self.parWgsl(kvf) ? _wgOut : (String*)0;
            if (spv != (Array*)0)
                vspv = self.parSpirv(kvf) ? _sOut : (Array*)0;
            _m = sm;
            _mWhy = keepWhy;
            _parExtraMeta = meta;
            }
        // The sliced form (#146): from the sliced copy, where the block's
        // arrays of structs used by fields alone become one array a field;
        // `slice=` words say which, and `sliced` keeps a runtime that knows no
        // slicing from taking it. Not for an outlined block. As the reference.
        String* smsl = (String*)0;
        String* sptx = (String*)0;
        String* swgsl = (String*)0;
        Array* sspv = (Array*)0;
        if (!noForms && !tensorK && _mFieldWhere == (String*)0 && _mStructsSeen && kmod != (IRModule*)0
            && (mslText != (String*)0 || ptx != (String*)0 || wgsl != (String*)0 || spv != (Array*)0))
            {
            if (_kslMod == (IRModule*)0 && _kPrinted != (String*)0 && _kPrinted.byteLength() <= ((u32)64 << (u32)20))
                {
                _kslMod = parKernelModuleVT((u32)0, false);
                if (_kslMod != (IRModule*)0)
                    for (u32 q = (u32)0; q < _kslMod.funcs().count(); q = q + (u32)1)
                        _kslFns.set((Hashable*)((IRFunc*)_kslMod.funcs().get(q)).name(), _kslMod.funcs().get(q));
                }
            IRFunc* kslf = (IRFunc*)_kslFns.get((Hashable*)f.name());
            String* sw = new String();
            IRModule* sm2 = _m;
            if (kslf != (IRFunc*)0)
                {
                Array* keepReport = _mFieldReport;
                bool keepSeen = _mStructsSeen;
                _m = _kslMod;
                parStructsRewrite(kslf, sw);
                _m = sm2;
                _mFieldReport = keepReport;
                _mStructsSeen = keepSeen;
                }
            if (sw.hasSuffix(String.withCString(" sliced")))
                {
                Array* ivs0 = parIvarNames(fcls);
                Array* ivs = new Array();
                for (u32 q = (u32)0; ivs0 != (Array*)0 && q < ivs0.count(); q = q + (u32)1)
                    ivs.add(ivs0.get(q));
                _m = _kslMod;
                IRValue* sSelf = kslf.params().count() > (u32)0 ? (IRValue*)kslf.params().get((u32)0) : (IRValue*)0;
                String* sObj = sSelf != (IRValue*)0 ? self.mslPointee(sSelf.ty()) : (String*)0;
                IRLayout* sLay = sObj != (String*)0 ? self.mslLayoutOf(sObj) : (IRLayout*)0;
                u32 nf = sLay != (IRLayout*)0 ? sLay.fieldCount() : (u32)0;
                while (ivs.count() + (u32)1 < nf)
                    ivs.add((Object*)String.withFormat("$slice%u", ivs.count()));
                String* smeta = parFootprintWords(kslf, ivs);
                smeta.append(parCostWords(kslf));
                smeta.append(sw);
                String* meta2 = _parExtraMeta;
                String* keepWhy2 = _mWhy;
                _parExtraMeta = smeta;
                if (mslText != (String*)0)
                    smsl = self.parMsl(kslf);
                if (ptx != (String*)0)
                    sptx = self.parPtx(kslf);
                if (wgsl != (String*)0)
                    swgsl = self.parWgsl(kslf) ? _wgOut : (String*)0;
                if (spv != (Array*)0)
                    sspv = self.parSpirv(kslf) ? _sOut : (Array*)0;
                _parExtraMeta = meta2;
                _mWhy = keepWhy2;
                _m = sm2;
                }
            }
        _mSubn = false;
        Array* all = new Array();
        if (serialBlock)
            {
            String* marker = String.withCString("// xcpar serial\n");
            for (u32 q = (u32)0; q < marker.byteLength(); q = q + (u32)1)
                all.add((Object*)Number.withU8(marker.byteAt(q)));
            }
        // The plain forms' text, then the variants', then the SPIR-V modules
        // in the same order (the reference explains).
        for (u32 t = (u32)0; t < (u32)9; t = t + (u32)1)
            {
            String* text = t == (u32)0 ? mslText : t == (u32)1 ? ptx : t == (u32)2 ? wgsl
                         : t == (u32)3 ? vmsl : t == (u32)4 ? vptx : t == (u32)5 ? vwgsl
                         : t == (u32)6 ? smsl : t == (u32)7 ? sptx : swgsl;
            if (text == (String*)0 || text.byteLength() == (u32)0)
                continue;
            while (all.count() % (u32)4 != (u32)0)
                all.add((Object*)Number.withU8((u8)0));
            for (u32 q = (u32)0; q < text.byteLength(); q = q + (u32)1)
                all.add((Object*)Number.withU8(text.byteAt(q)));
            all.add((Object*)Number.withU8((u8)0));
            }
        for (u32 t = (u32)0; t < (u32)3; t = t + (u32)1)
            {
            Array* mod = t == (u32)0 ? spv : t == (u32)1 ? vspv : sspv;
            if (mod == (Array*)0 || mod.count() == (u32)0)
                continue;
            while (all.count() % (u32)4 != (u32)0)
                all.add((Object*)Number.withU8((u8)0));
            for (u32 q = (u32)0; q < mod.count(); q = q + (u32)1)
                all.add(mod.get(q));
            }
        // A block the run must check and no form to carry the check runs
        // serially (as the reference).
        Array* fg = (Array*)_parGuards.get((Hashable*)fcls);
        bool serialMarked = serialBlock;
        if (all.count() == (u32)0 && fg != (Array*)0 && fg.count() > (u32)0)
            {
            String* marker2 = String.withCString("// xcpar serial\n");
            for (u32 q = (u32)0; q < marker2.byteLength(); q = q + (u32)1)
                all.add((Object*)Number.withU8(marker2.byteAt(q)));
            serialMarked = true;
            }
        // A block with the serial marker runs as its loop does, one run over
        // the range on one thread: its run() is no kernel, so the vectoriser
        // does not take its items as independent (#942). As the reference.
        if (serialMarked)
            f.setParKernel((u8)PARK_NONE);
        if (all.count() > (u32)0)
            {
            kernelBytes = all;
            msl = String.withCString("");
            }
        else
            {
            // The first form's reason, of those the target has: Vulkan's
            // before CUDA's, so a Linux build that carries both (2026-10-28)
            // still says what Vulkan could not do. As the reference.
            _mWhy = (String*)0;
            if (_parMetal) _mWhy = mslWhy;
            if (_mWhy == (String*)0 && _parSPIRV) _mWhy = spvWhy;
            if (_mWhy == (String*)0 && _parPTX) _mWhy = ptxWhy;
            if (_mWhy == (String*)0 && _parWGSL) _mWhy = wgslWhy;
            // An array reduction CUDA could take but did not says why, rather
            // than the printers with no form for any (#143).
            if (arrRed && _mWhy != (String*)0 && _mWhy.equals(arrWhy) && _parPTX && ptxWhy != (String*)0)
                _mWhy = ptxWhy;
            // An array of structs left as it was says why itself.
            if (_mWordWhy != (String*)0)
                _mWhy = _mWordWhy;
            }
        if (msl == (String*)0 && (_parMetal || _parPTX || _parSPIRV || _parWGSL))
            {
            // On a target with a GPU, say why this block stays on the CPU.
            String* cls = f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4);
            // A loop the compiler lifted by itself says so only under
            // -Wpar-auto: a plain program is not told about a block it never
            // wrote. As the reference.
            bool lifted = parIsAutoBlock(cls.substringBytes((u32)8, cls.byteLength() - (u32)8));
            String* w = String.withCString(lifted ? "this loop runs on the CPU only (--par-style), because "
                                                  : "this 'par' block runs on the CPU only, because ");
            String* why = _mWhy;
            w.append(why != (String*)0 ? why : String.withCString("its GPU version cannot express something it uses yet"));
            // A :scan's passes are the compiler's, not written blocks: they
            // say nothing (#144), nor do a tensor expression's kernels.
            if (!parIsScanBlock(cls.substringBytes((u32)8, cls.byteLength() - (u32)8)) && !tensorKernel)
                self.warnAtNode(String.withCString(lifted ? "par-auto" : "par-gpu"), w, (Node*)_classDecls.get((Hashable*)cls));
            }
        // -Wpar-fields (#146): on a target with a GPU, the fields of each
        // array of structs the block uses (parFieldReport).
        if (_mFieldReport != (Array*)0 && (_parMetal || _parPTX || _parSPIRV || _parWGSL))
            {
            String* cls = f.name().substringBytes((u32)0, f.name().byteLength() - (u32)4);
            String* bn = cls.substringBytes((u32)8, cls.byteLength() - (u32)8);
            if (!parIsScanBlock(bn))
                {
                for (u32 q = (u32)0; q < _mFieldReport.count(); q = q + (u32)1)
                    {
                    String* w = String.withCString(parIsAutoBlock(bn) || _mFieldWhere != (String*)0
                                                   ? "this loop (--par-style) " : "this 'par' block ");
                    w.append((String*)_mFieldReport.get(q));
                    // An outlined block (the optimiser's, after the front end
                    // has printed its warnings) says it at its loop, now.
                    if (_mFieldWhere != (String*)0)
                        Stdio.error(String.withFormat("%s: warning: %s\n", _mFieldWhere.cString(), w.cString()));
                    else
                        self.warnAtNode(String.withCString("par-fields"), w, (Node*)_classDecls.get((Hashable*)cls));
                    }
                }
            }
        _mFieldReport = (Array*)0;
        // No form to run, but the run still checks the block's arrays against
        // each other (ParDevice.bufferOverlap) from the header line: a block
        // with no form gets that line alone, `// xcpar cpu`, with every
        // captured pointer to numbers. As the reference.
        if (msl == (String*)0 && kernelBytes == (Array*)0)
            {
            msl = String.withCString("// xcpar cpu");
            IRValue* selfV = f.params().count() > (u32)0 ? (IRValue*)f.params().get((u32)0) : (IRValue*)0;
            String* selfPointee = selfV != (IRValue*)0 ? self.mslPointee(selfV.ty()) : (String*)0;
            IRLayout* bl = selfPointee != (String*)0 && IRType.isAgg(selfPointee) ? self.layoutOfAgg(selfPointee) : (IRLayout*)0;
            for (u32 k = (u32)3; bl != (IRLayout*)0 && k < bl.fieldCount(); k = k + (u32)1)
                {
                String* e = self.mslPointee(bl.typeAt(k));
                if (e == (String*)0 || IRType.isAgg(e) || self.irWidth(e) == 0)
                    continue;
                // An array reduction's pointer is a chunk's own copy, or the
                // array itself, which no other buffer names.
                if (_mArrRed.get((Hashable*)String.withU32(k)) != (Object*)0)
                    continue;
                msl.appendCString(" buf=");
                msl.append(String.withU32(bl.offsetAt(k)));
                msl.appendCString(":");
                msl.append(String.withU32(k - (u32)3));
                msl.appendCString(":");
                msl.append(String.withU32(self.irWidth(e)));
                }
            // …and their footprints, the words a printed form's header has
            // (#1875): without them the overlap test cannot bound a buffer's
            // span, so every such block with two arrays, one written, ran on
            // one thread. As the reference.
            msl.append(parFootprintWords(f, parIvarNames(fcls)));
            // A tensor's matrix product: its arrays and strides, which the
            // CPU's tiles read (ParGemm.tensorRun) when no GPU form takes it.
            if (tensorKernel)
                msl.append(ParMMScan.words(self, f));
            // A block writing f4 arrays: the parity its chunks start on.
            Object* pp = _parPairs != (Map*)0 ? _parPairs.get((Hashable*)fcls) : (Object*)0;
            if (pp != (Object*)0)
                {
                msl.appendCString(" pairs=");
                msl.append(String.withU32(((Number*)pp).asU32()));
                }
            msl.appendCString("\n");
            }
        if (msl == (String*)0)
            msl = String.withCString("");
        for (u32 j = (u32)0; j < _m.syms().count(); j = j + (u32)1)
            {
            IRSymbol* sym = (IRSymbol*)_m.syms().get(j);
            if (sym.kind() != (u8)SYM_STRINGLIT || sym.bytes() == (Array*)0 || sym.bytes().count() < tag.byteLength())
                continue;
            bool same = true;
            for (u32 q = (u32)0; q < tag.byteLength() && same; q = q + (u32)1)
                if (((Number*)sym.bytes().get(q)).asU32() != (u32)tag.byteAt(q))
                    same = false;
            if (!same)
                continue;
            Array* nb = new Array();
            if (kernelBytes != (Array*)0)
                {
                for (u32 q = (u32)0; q < kernelBytes.count(); q = q + (u32)1)
                    nb.add(kernelBytes.get(q));
                }
            for (u32 q = (u32)0; q < msl.byteLength(); q = q + (u32)1)
                nb.add((Object*)Number.withU8(msl.byteAt(q)));
            // Keep the terminator the literal had — its trailing NULs only:
            // the reductions listed after the tag (bug 645) are not the kernel's.
            u32 z = sym.bytes().count();
            while (z > tag.byteLength() && ((Number*)sym.bytes().get(z - (u32)1)).asU32() == (u32)0)
                z = z - (u32)1;
            for (u32 q = z; q < sym.bytes().count(); q = q + (u32)1)
                nb.add(sym.bytes().get(q));
            sym.setBytes(nb);
            }
        }

    // Whether a string literal's bytes start with tag.
    final bool parSymHasPrefix(IRSymbol* sym, String* tag)
        {
        if (sym.kind() != (u8)SYM_STRINGLIT || sym.bytes() == (Array*)0 || sym.bytes().count() < tag.byteLength())
            return false;
        for (u32 q = (u32)0; q < tag.byteLength(); q = q + (u32)1)
            if (((Number*)sym.bytes().get(q)).asU32() != (u32)tag.byteAt(q))
                return false;
        return true;
        }

    final bool parReleases(IRFunc* f)
        {
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            Array* ins = ((IRBlock*)f.blocks().get(b)).insns();
            for (u32 i = (u32)0; i < ins.count(); i = i + (u32)1)
                if (((IRInsn*)ins.get(i)).isOp(opRelease))
                    return true;
            }
        return false;
        }

    // `Stdio$printf` reads as `Stdio.printf`, and an overload's `__double` tail goes.
    // A data global the block's kernel would name (glob=) that the block's
    // gpuGlobal() cannot locate, or nil. That method knows only the globals
    // the body names itself; one a helper uses arrives with the helper once
    // it is inlined, and the run then refused the kernel with no warning at
    // compile time. Compared as the run compares: the IR name against the
    // method's string literals. The method is in the program's module
    // (`mod`); the kernel may be in the kernels' copy (`runMod`), which
    // holds only what they need. As the reference.
    final String* parUnlocatedGlobal(IRModule* runMod, IRModule* mod, IRFunc* run, String* cls)
        {
        String* want = String.withString(cls);
        want.appendCString("$gpuGlobal");
        IRFunc* lookup = (IRFunc*)0;
        for (u32 i = (u32)0; i < mod.funcs().count(); i = i + (u32)1)
            if (((IRFunc*)mod.funcs().get(i)).name().equals(want))
                lookup = (IRFunc*)mod.funcs().get(i);
        if (lookup == (IRFunc*)0)
            return (String*)0;
        // Symbols by the modules' own index (symNamed): a map of every
        // symbol built for each block made a unit of many blocks quadratic.
        Set* known = new Set();
        for (u32 b = (u32)0; b < lookup.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)lookup.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                for (u32 k = (u32)0; k < ip.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)ip.ops().get(k);
                    if (o.kind() != (u8)OPK_SYM)
                        continue;
                    IRSymbol* ls = mod.symNamed(o.name());
                    if (ls == (IRSymbol*)0 || ls.kind() != (u8)SYM_STRINGLIT || ls.bytes() == (Array*)0)
                        continue;
                    String* t = new String();
                    for (u32 q = (u32)0; q < ls.bytes().count(); q = q + (u32)1)
                        {
                        u8 c = (u8)((Number*)ls.bytes().get(q)).asU32();
                        if (c != (u8)0)
                            t.appendByte(c);
                        }
                    known.add((Hashable*)t);
                    }
                }
            }
        for (u32 b = (u32)0; b < run.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)run.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (!ip.isOp(opAddrOf) || ip.ops().count() == 0
                    || ((IROperand*)ip.ops().get((u32)0)).kind() != (u8)OPK_SYM)
                    continue;
                String* gn = ((IROperand*)ip.ops().get((u32)0)).name();
                IRSymbol* gs = runMod.symNamed(gn);
                if (gs == (IRSymbol*)0 || gs.kind() != (u8)SYM_DATAGLOBAL || gn.hasPrefix(String.withCString("__sinit_"))
                    || gn.hasPrefix(String.withCString("__sdata_")) || gn.hasSuffix(String.withCString("$init")))
                    continue;
                if (!known.contains((Hashable*)gn))
                    return gn;
                }
            }
        return (String*)0;
        }

    // The first pure library function (#1589) or own-index writer (#1774) f
    // or a function it calls here calls, or 0.
    final String* parLibraryCall(IRFunc* f, Map* seen)
        {
        if ((_pureImports == (Map*)0 && _ownIdxImports == (Map*)0) || seen.get((Hashable*)f.name()) != (Object*)0)
            return (String*)0;
        seen.set((Hashable*)f.name(), (Object*)f);
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.opc() != opCall || n.ops().count() == (u32)0)
                    continue;
                IROperand* c = (IROperand*)n.ops().get((u32)0);
                if (c.kind() != (u8)OPK_SYM)
                    continue;
                if (_pureImports != (Map*)0 && _pureImports.get((Hashable*)c.name()) != (Object*)0)
                    return c.name();
                if (_ownIdxImports != (Map*)0 && _ownIdxImports.get((Hashable*)c.name()) != (Object*)0)
                    return c.name();
                IRFunc* callee = (IRFunc*)_parFns.get((Hashable*)c.name());
                if (callee != (IRFunc*)0)
                    {
                    String* inner = parLibraryCall(callee, seen);
                    if (inner != (String*)0)
                        return inner;
                    }
                }
            }
        return (String*)0;
        }

    // The markers the par blocks relied on (#1589), each referenced from a
    // load-time function as the class layout's symbol is (#1572): the loader
    // then refuses a library rebuilt with one of those functions impure,
    // rather than the program racing on it.
    final void parPureRefs(void)
        {
        if (_pureUsed == (Map*)0 || _pureUsed.count() == (u32)0)
            return;
        Array* mks = _pureUsed.allKeys();
        mks.sort();
        u32 h = (u32)2166136261;
        String* seed = String.withString(_pureTag != (String*)0 ? _pureTag : String.withCString(""));
        for (u32 i = (u32)0; i < mks.count(); i = i + (u32)1)
            seed.append((String*)mks.get(i));
        for (u32 i = (u32)0; i < seed.byteLength(); i = i + (u32)1)
            {
            h = h ^ (u32)seed.byteAt(i);
            h = h * (u32)16777619;
            }
        String* fname = String.withFormat("__xc_pure_refs_%08x", h);
        String* vp = String.withCString("Ptr(Void, unbanked)");
        String* vpp = String.withCString("Ptr(Ptr(Void, unbanked), unbanked)");
        IRFunc* fn = new IRFunc();
        fn.setName(fname);
        IRValue* mem = new IRValue(String.withCString("Mem"));
        fn.addParam(mem);
        IRBlock* b = new IRBlock(String.withCString("bb_entry"));
        for (u32 i = (u32)0; i < mks.count(); i = i + (u32)1)
            {
            String* mk = (String*)mks.get(i);
            IRSymbol* ms = IRSymbol.func(mk, String.withCString("() -> I32"), false, false);
            ms.setAttr(String.withCString("extern"), true);
            _m.addSym(ms);
            String* rn = String.withCString("__xcc_pure_ref_");
            rn.append(mk);
            _m.addSym(IRSymbol.dataGlobal(rn, vp));
            IRInsn* a = IRInsn.with(String.withCString("AddrOf"));
            a.add(IROperand.sym(mk));
            IRValue* av = new IRValue(vp);
            a.setRes(av);
            b.add(a);
            IRInsn* r = IRInsn.with(String.withCString("AddrOf"));
            r.add(IROperand.sym(rn));
            IRValue* rv = new IRValue(vpp);
            r.setRes(rv);
            b.add(r);
            IRInsn* st = IRInsn.with(String.withCString("Store"));
            st.add(IROperand.useVal(rv));
            st.add(IROperand.useVal(av));
            st.add(IROperand.useVal(mem));
            IRValue* nm = new IRValue(String.withCString("Mem"));
            st.setMemRes(nm);
            b.add(st);
            mem = nm;
            }
        IRInsn* ret = IRInsn.with(String.withCString("Return"));
        ret.add(IROperand.useVal(mem));
        b.setTerm(ret);
        fn.addBlock(b);
        _m.addFunc(fn);
        _m.addSym(IRSymbol.func(fname, String.withCString("() -> Void"), false, false));
        _m.modinits().add((Object*)fname);
        }

    // Whether the function named returns a value that depends on its
    // arguments' values alone (#1589): no memory touched (no load or store,
    // no address but a string constant's), and no call but to such a function
    // here, a maths intrinsic, or a trap (a check that stops the program).
    // What a library's interface calls pure, for its clients' par blocks.
    final bool libPureFn(String* name, u32 depth, Map* memo, Map* lits)
        {
        Object* had = memo.get((Hashable*)name);
        if (had != (Object*)0)
            return ((Number*)had).asU32() == (u32)1;
        if (depth > (u32)4)
            return false;
        IRFunc* f = (IRFunc*)_parFns.get((Hashable*)name);
        if (f == (IRFunc*)0 || f.blocks().count() == (u32)0)
            return false;
        memo.set((Hashable*)name, (Object*)Number.withU32((u32)0));   // recursion: not pure
        bool ok = true;
        for (u32 b = (u32)0; ok && b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; ok && i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                u16 oc = n.opc();
                IROperand* c = n.ops().count() > (u32)0 ? (IROperand*)n.ops().get((u32)0) : (IROperand*)0;
                if (oc == opCall)
                    {
                    if (c == (IROperand*)0 || c.kind() != (u8)OPK_SYM)
                        ok = false;
                    else if (!IRRuntime.isTrap(c.name()) && !parMathIntrinsic(c.name())
                             && !libPureFn(c.name(), depth + (u32)1, memo, lits))
                        ok = false;
                    continue;
                    }
                // An address nothing uses (a static method's class data's)
                // touches nothing; a string constant's is read-only.
                if (oc == opAddrOf)
                    {
                    bool lit = c != (IROperand*)0 && c.kind() == (u8)OPK_SYM && lits.get((Hashable*)c.name()) != (Object*)0;
                    if (!lit && (n.res() == (IRValue*)0 || libValueUsed(f, n.res())))
                        ok = false;
                    continue;
                    }
                if (!IROp.has(oc, OPF_PURE))
                    ok = false;
                }
            }
        memo.set((Hashable*)name, (Object*)Number.withU32(ok ? (u32)1 : (u32)0));
        return ok;
        }

    // Whether any instruction, phi or terminator of f uses v.
    final bool libValueUsed(IRFunc* f, IRValue* v)
        {
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            Array* all = new Array();
            all.addAll(bb.phis());
            all.addAll(bb.insns());
            if (bb.term() != (IRInsn*)0)
                all.add((Object*)bb.term());
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(i);
                for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)n.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() == v)
                        return true;
                    }
                }
            }
        return false;
        }

    // The module's functions libPureFn calls pure, by name.
    final Map* libPureFns(void)
        {
        Map* out = new Map();
        if (_parFns == (Map*)0)
            return out;
        Map* lits = new Map();
        for (u32 i = (u32)0; i < _m.syms().count(); i = i + (u32)1)
            {
            IRSymbol* s = (IRSymbol*)_m.syms().get(i);
            if (s.kind() == (u8)SYM_STRINGLIT)
                lits.set((Hashable*)s.name(), (Object*)s);
            }
        Map* memo = new Map();
        for (u32 i = (u32)0; i < _m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)_m.funcs().get(i);
            if (libPureFn(f.name(), (u32)0, memo, lits))
                out.set((Hashable*)f.name(), (Object*)f.name());
            }
        return out;
        }

    // What a kernel may call outside the program: the static-init once (the
    // host has run it before any block starts), the bounds checks of a
    // -fbounds-check build, block copies, and the maths every GPU has natively.
    final bool parAllowedExternal(String* n)
        {
        String* ok = String.withCString(" _xtc_sinit_run _xt_check_bounds _xt_check_bounds_end _xt_check_bounds_n _xt_check_object _xt_check_vtbl _xt_div_zero memcpy memmove memset sqrt sqrtf sin sinf cos cosf exp expf log logf pow powf floor floorf fma fmaf fabs fabsf abs tanh tanhf _xm_sqrt _xm_sqrtf _xm_sin _xm_sinf _xm_cos _xm_cosf _xm_exp _xm_expf _xm_ln _xm_lnf _xm_pow _xm_powf _xm_tanh _xm_tanhf ");
        String* key = String.withCString(" ");
        key.append(n);
        key.appendCString(" ");
        return ok.contains(key);
        }

    // The maths intrinsics (par-blocks.md §2), as Math's methods: allowed by
    // name without looking inside, because each target implements them its own
    // way (in assembly on the 6502 and the 68000) and a GPU has every one.
    final bool parMathIntrinsic(String* n)
        {
        if (!n.hasPrefix(String.withCString("Math$")))
            return false;
        String* m = String.withCString(" ");
        for (u32 i = (u32)5; i < n.byteLength(); i = i + (u32)1)
            {
            if (n.byteAt(i) == (u8)'_' && i + (u32)1 < n.byteLength() && n.byteAt(i + (u32)1) == (u8)'_')
                break;
            m.appendByte(n.byteAt(i));
            }
        m.appendCString(" ");
        return String.withCString(" sqrt sin cos exp ln pow min max abs floor fma ").contains(m);
        }

    final String* parReason(IRFunc* f)
        {
        String* known = (String*)_parVerdict.get((Hashable*)f.name());
        if (known != (String*)0)
            return known;
        _parOnStack.set((Hashable*)f.name(), (Object*)f);
        String* why = parScan(f);
        _parOnStack.remove((Hashable*)f.name());
        _parVerdict.set((Hashable*)f.name(), (Object*)why);
        return why;
        }

    final String* parScan(IRFunc* f)
        {
        Map* def = new Map();
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                if (ip.res() != (IRValue*)0)
                    def.set((Hashable*)String.withU32(ip.res().seq()), (Object*)ip);
                }
            }
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ip = (IRInsn*)bb.insns().get(i);
                u16 oc = ip.opc();
                if (oc == opRetain || oc == opRelease || oc == opAutorelease || oc == opWeakLoad || oc == opWeakRegister || oc == opWeakUnregister)
                    return String.withCString("uses an ARC'd value (a class instance, String, Array, Map or block)");
                if (oc == opCallIndirect || oc == opCallBankedIndirect || oc == opVTblDispatch || oc == opVTblLoad || oc == opProtoDispatch || oc == opProtoLoad)
                    return String.withCString("makes a dynamic call (a virtual or protocol call, a function pointer or a callback)");
                if (oc == opVaStart || oc == opVaArg)
                    return String.withCString("uses varargs");
                if (oc == opAsm)
                    return String.withCString("contains inline assembly");
                if (oc == opStore || oc == opStoreVolatile || oc == opAggStore)
                    {
                    String* g = parGlobalWritten(ip, def);
                    // A class's static-init guard (inlined where there are no
                    // threads) is the host's business: it has run before any
                    // block starts.
                    if (g != (String*)0 && !g.hasPrefix(String.withCString("__sinit_")))
                        {
                        String* r = String.withCString("writes the global '");
                        r.append(self.parShown(g));
                        r.appendCString("' (a global can be read, and a global array written element by element)");
                        return r;
                        }
                    continue;
                    }
                if (oc == opCall || oc == opCallBanked || oc == opCallCloaked)
                    {
                    if (ip.ops().count() == (u32)0 || ((IROperand*)ip.ops().get((u32)0)).kind() != (u8)OPK_SYM)
                        return String.withCString("makes a dynamic call (a virtual or protocol call, a function pointer or a callback)");
                    String* name = ((IROperand*)ip.ops().get((u32)0)).name();
                    if (name.equals(String.withCString("_xtc_alloc")) || name.equals(String.withCString("_xtc_alloc_object")) || name.hasPrefix(String.withCString("_xtc_new")))
                        return String.withCString("allocates on the heap ('new')");
                    if (parMathIntrinsic(name))
                        continue;
                    // A class's static initialiser, behind its `__sinit_` guard:
                    // the host has run it before any block starts.
                    if (name.hasSuffix(String.withCString("$init")))
                        {
                        String* gn = String.withCString("__sinit_");
                        gn.append(name.substringBytes((u32)0, name.byteLength() - (u32)5));
                        if (_parSyms.get((Hashable*)gn) != (Object*)0)
                            continue;
                        }
                    // A subscript check is allowed by name: outside the program
                    // in a -fbounds-check build, Checked.xc's own body (which
                    // writes to stderr) under -fbounds-check=light.
                    if (IRRuntime.isRuntime(name) && parAllowedExternal(name))
                        continue;
                    IRFunc* callee = (IRFunc*)_parFns.get((Hashable*)name);
                    if (callee == (IRFunc*)0)
                        {
                        if (parAllowedExternal(name))
                            continue;
                        // A library function its interface says is pure
                        // (#1589): its result depends on its arguments' values
                        // alone, so a call is like arithmetic here. The block
                        // keeps the CPU (parLibraryCall), and the program refers
                        // to the library's marker for it (parPureRefs).
                        String* mk = _pureImports != (Map*)0 ? (String*)_pureImports.get((Hashable*)name) : (String*)0;
                        // A library's own-index writer (#1774): it writes
                        // through a pointer argument only at the element its
                        // index argument names, which parDependence places as
                        // the block's own accesses. Its marker likewise.
                        if (mk == (String*)0 && _ownIdxImports != (Map*)0)
                            mk = (String*)_ownIdxImports.get((Hashable*)name);
                        if (mk != (String*)0)
                            {
                            if (_pureUsed == (Map*)0)
                                _pureUsed = new Map();
                            _pureUsed.set((Hashable*)mk, (Object*)mk);
                            continue;
                            }
                        String* r = String.withCString("calls '");
                        r.append(self.parShown(name));
                        r.appendCString("', which is outside the program and cannot run on a GPU");
                        return r;
                        }
                    if (_parOnStack.get((Hashable*)name) != (Object*)0)
                        {
                        String* r = String.withCString("calls '");
                        r.append(self.parShown(name));
                        r.appendCString("' recursively; a GPU has no call stack for recursion");
                        return r;
                        }
                    String* inner = parReason(callee);
                    if (inner.byteLength() > (u32)0)
                        {
                        String* r = String.withCString("calls '");
                        r.append(self.parShown(name));
                        r.appendCString("', which ");
                        r.append(inner);
                        return r;
                        }
                    }
                }
            }
        return String.withCString("");
        }

    // The global a store writes, when its address is the global itself or a
    // field of it. An element of a global ARRAY is a buffer write: allowed.
    final String* parGlobalWritten(IRInsn* st, Map* def)
        {
        if (st.ops().count() == (u32)0 || ((IROperand*)st.ops().get((u32)0)).kind() != (u8)OPK_USE)
            return (String*)0;
        IRInsn* d = (IRInsn*)def.get((Hashable*)String.withU32(((IROperand*)st.ops().get((u32)0)).val().seq()));
        for (u32 hops = (u32)0; d != (IRInsn*)0 && hops < (u32)64; hops = hops + (u32)1)
            {
            if (d.isOp(opAddrOf))
                {
                if (d.ops().count() > (u32)0 && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_SYM)
                    {
                    String* n = ((IROperand*)d.ops().get((u32)0)).name();
                    IRSymbol* s = (IRSymbol*)_parSyms.get((Hashable*)n);
                    if (s != (IRSymbol*)0 && s.kind() == (u8)SYM_DATAGLOBAL)
                        return n;
                    }
                return (String*)0;
                }
            if (!d.isOp(opFieldAddr) && !d.isOp(opBitcast))
                return (String*)0;
            if (d.ops().count() == (u32)0 || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_USE)
                return (String*)0;
            d = (IRInsn*)def.get((Hashable*)String.withU32(((IROperand*)d.ops().get((u32)0)).val().seq()));
            }
        return (String*)0;
        }
    }
