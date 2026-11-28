// OptParTensorFields.xc — a block's tensors in its kernel, ported from the
// reference's XTIROptParTensorFields (src/xtc/ir/XTIRParCheck.m).
// One of the files class Opt is split into; Opt.xc says how the files layer.

#import "Foundation.xc"
#import <Ir>
#import "IrDefs.xc"
#import <IrParse>
#import "Process.xc"
#import "OptDefs.xc"
#import <OptBase>

    class Opt (ParTensorFields)
    {
    // ── par-tensor-fields ────────────────────────────────────────────────
    //
    // The kernel module only, after inlining. The CPU's run() indexes a
    // captured tensor through its header: the accessor, inlined, loads the
    // storage from the tensor's field, the elements from the storage, and the
    // offset and strides from the header. No GPU can follow the first two
    // pointers, so the parser gives each captured tensor hidden fields set at
    // the site (`__par_<t>_d` the storage's elements, `_n` its bytes, `_o` the
    // offset, `_s<k>` the strides), and here each load through the tensor's
    // field becomes a load of its hidden field. A use of the header this does
    // not know leaves the kernel unprintable, and the block keeps the CPU.
    // _ptfMap, per run function: a tensor field's index (a String) -> its
    // `_d` field's (a Number). _ptfOK: per such function, whether every use
    // was rewritten (Opt.setTensorFields, Opt.tensorFieldsDone). As the
    // reference.

    // The instructions (phis, body, terminator) that use value v.
    final Array* ptfUsers(IRFunc* fn, IRValue* v)
        {
        Array* out = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            Array* all = new Array();
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                all.add(bb.phis().get(i));
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                all.add(bb.insns().get(i));
            if (bb.term() != (IRInsn*)0)
                all.add((Object*)bb.term());
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(i);
                for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)n.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() == v)
                        {
                        out.add((Object*)n);
                        break;
                        }
                    }
                }
            }
        return out;
        }

    // The block holding instruction n.
    final IRBlock* ptfBlockOf(IRFunc* fn, IRInsn* n)
        {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                if ((IRInsn*)bb.insns().get(i) == n)
                    return bb;
            }
        return (IRBlock*)0;
        }

    final u32 ptfIndexIn(IRBlock* bb, IRInsn* n)
        {
        for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
            if ((IRInsn*)bb.insns().get(i) == n)
                return i;
        return bb.insns().count();
        }

    // o's constant value, through Const and integer widenings and narrowings.
    final bool ptfConst(Map* defs, IROperand* o, i64* out)
        {
        if (o.kind() == (u8)OPK_IMMI)
            {
            *out = o.imm();
            return true;
            }
        if (o.kind() != (u8)OPK_USE)
            return false;
        IRInsn* d = (IRInsn*)defs.get((Hashable*)o.val());
        if (d == (IRInsn*)0 || d.ops().count() == (u32)0)
            return false;
        if (d.isOp(opConst) || d.isOp(opZExt) || d.isOp(opSExt) || d.isOp(opTrunc))
            return ptfConst(defs, (IROperand*)d.ops().get((u32)0), out);
        return false;
        }

    // `FieldAddr self, #field`, of type ptrType, inserted before `before`.
    final IRValue* ptfFieldBefore(IRFunc* fn, IRInsn* before, i64 field, String* ptrType)
        {
        IRBlock* bb = ptfBlockOf(fn, before);
        u32 at = ptfIndexIn(bb, before);
        IRValue* v = new IRValue(ptrType);
        IRInsn* fa = IRInsn.with(String.withCString("FieldAddr"));
        fa.copyDbg(before);
        fa.setRes(v);
        fa.add(IROperand.useVal((IRValue*)fn.params().get((u32)0)));
        fa.add(IROperand.immI(field, String.withCString("U8")));
        bb.insns().insert(at, (Object*)fa);
        return v;
        }

    final bool ptfIsField(IRInsn* n, IRValue* base, i64* field)
        {
        if (!n.isOp(opFieldAddr) || n.ops().count() != (u32)2)
            return false;
        IROperand* b = (IROperand*)n.ops().get((u32)0);
        IROperand* f = (IROperand*)n.ops().get((u32)1);
        if (b.kind() != (u8)OPK_USE || b.val() != base || f.kind() != (u8)OPK_IMMI)
            return false;
        *field = f.imm();
        return true;
        }

    // A Load whose address is value a: its memory input, else none.
    final IROperand* ptfLoadOf(IRInsn* n, IRValue* a)
        {
        if (!n.isOp(opLoad) || n.ops().count() != (u32)2)
            return (IROperand*)0;
        IROperand* o = (IROperand*)n.ops().get((u32)0);
        if (o.kind() != (u8)OPK_USE || o.val() != a)
            return (IROperand*)0;
        return (IROperand*)n.ops().get((u32)1);
        }

    // A pointer to t, in the window of the pointer type pt.
    static String* ptfPtrTo(String* t, String* pt)
        {
        u32 c = (u32)0;
        for (u32 i = (u32)0; i < pt.byteLength(); i = i + (u32)1)
            if (pt.byteAt(i) == (u8)',')
                c = i;
        String* out = String.withCString("Ptr(");
        out.append(t);
        out.append(pt.substringBytes(c, pt.byteLength() - c));
        return out;
        }

    final void ptfReplaceUses(IRFunc* fn, IRValue* from, IRValue* to)
        {
        self.forwardMem(fn, from, to);
        }

    // One tensor field x (`FieldAddr self, #k`) whose hidden fields start at
    // kd: every use rewritten, the dead instructions in `gone`. false for a
    // use it does not know.
    final bool ptfRewrite(IRFunc* fn, IRInsn* x, i64 kd, Map* defs, Array* gone)
        {
        Array* us = ptfUsers(fn, x.res());
        for (u32 ui = (u32)0; ui < us.count(); ui = ui + (u32)1)
            {
            IRInsn* u = (IRInsn*)us.get(ui);
            i64 j = (i64)0;
            if (!ptfIsField(u, x.res(), &j))
                return false;
            if (j == (i64)1)
                {
                // The storage, then its elements, then a cast to the
                // elements' type: the cast's value is now a load of `_d`.
                Array* ls = ptfUsers(fn, u.res());
                for (u32 li = (u32)0; li < ls.count(); li = li + (u32)1)
                    {
                    IRInsn* l = (IRInsn*)ls.get(li);
                    IROperand* m0 = ptfLoadOf(l, u.res());
                    if (m0 == (IROperand*)0 || l.res() == (IRValue*)0)
                        return false;
                    Array* zs = ptfUsers(fn, l.res());
                    for (u32 zi = (u32)0; zi < zs.count(); zi = zi + (u32)1)
                        {
                        IRInsn* z = (IRInsn*)zs.get(zi);
                        i64 zf = (i64)0;
                        if (!ptfIsField(z, l.res(), &zf) || zf != (i64)1)
                            return false;
                        Array* ds = ptfUsers(fn, z.res());
                        for (u32 di = (u32)0; di < ds.count(); di = di + (u32)1)
                            {
                            IRInsn* d = (IRInsn*)ds.get(di);
                            IROperand* m1 = ptfLoadOf(d, z.res());
                            if (m1 == (IROperand*)0 || d.res() == (IRValue*)0)
                                return false;
                            Array* casts = ptfUsers(fn, d.res());
                            for (u32 ci = (u32)0; ci < casts.count(); ci = ci + (u32)1)
                                {
                                IRInsn* c = (IRInsn*)casts.get(ci);
                                if (!c.isOp(opBitcast) || c.res() == (IRValue*)0)
                                    return false;
                                }
                            if (casts.count() == (u32)0)
                                {
                                gone.add((Object*)d);
                                if (d.memRes() != (IRValue*)0 && m1.kind() == (u8)OPK_USE)
                                    ptfReplaceUses(fn, d.memRes(), m1.val());
                                continue;
                                }
                            String* et = ((IRInsn*)casts.get((u32)0)).res().ty();
                            IRValue* h = ptfFieldBefore(fn, d, kd, Opt.ptfPtrTo(et, x.res().ty()));
                            IRBlock* db = ptfBlockOf(fn, d);
                            u32 at = ptfIndexIn(db, d);
                            IRValue* nv = new IRValue(et);
                            IRInsn* ld = IRInsn.with(String.withCString("Load"));
                            ld.copyDbg(d);
                            ld.setRes(nv);
                            ld.add(IROperand.useVal(h));
                            ld.add(m1);
                            ld.setMemRes(d.memRes());
                            db.insns().set(at, (Object*)ld);
                            for (u32 ci = (u32)0; ci < casts.count(); ci = ci + (u32)1)
                                {
                                IRInsn* c = (IRInsn*)casts.get(ci);
                                ptfReplaceUses(fn, c.res(), nv);
                                gone.add((Object*)c);
                                }
                            }
                        gone.add((Object*)z);
                        }
                    // The storage's load goes; its memory output is its input.
                    if (l.memRes() != (IRValue*)0 && m0.kind() == (u8)OPK_USE)
                        ptfReplaceUses(fn, l.memRes(), m0.val());
                    gone.add((Object*)l);
                    }
                }
            else if (j == (i64)2)
                {
                // The offset: a load of the `_o` field.
                Array* ls = ptfUsers(fn, u.res());
                for (u32 li = (u32)0; li < ls.count(); li = li + (u32)1)
                    {
                    IRInsn* l = (IRInsn*)ls.get(li);
                    IROperand* m = ptfLoadOf(l, u.res());
                    if (m == (IROperand*)0)
                        return false;
                    IRValue* h = ptfFieldBefore(fn, l, kd + (i64)2, u.res().ty());
                    l.ops().set((u32)0, (Object*)IROperand.useVal(h));
                    }
                }
            else if (j == (i64)4)
                {
                // The strides: element c a load of the `_s<c>` field.
                Array* es = ptfUsers(fn, u.res());
                for (u32 ei = (u32)0; ei < es.count(); ei = ei + (u32)1)
                    {
                    IRInsn* e = (IRInsn*)es.get(ei);
                    IROperand* m = ptfLoadOf(e, u.res());
                    if (m != (IROperand*)0)
                        {
                        IRValue* h = ptfFieldBefore(fn, e, kd + (i64)3, u.res().ty());
                        e.ops().set((u32)0, (Object*)IROperand.useVal(h));
                        continue;
                        }
                    i64 c = (i64)0;
                    if (!e.isOp(opElementAddr) || e.ops().count() != (u32)2)
                        return false;
                    IROperand* eb = (IROperand*)e.ops().get((u32)0);
                    if (eb.kind() != (u8)OPK_USE || eb.val() != u.res()
                        || !ptfConst(defs, (IROperand*)e.ops().get((u32)1), &c) || c < (i64)0 || c > (i64)7)
                        return false;
                    Array* ls = ptfUsers(fn, e.res());
                    for (u32 li = (u32)0; li < ls.count(); li = li + (u32)1)
                        {
                        IRInsn* l = (IRInsn*)ls.get(li);
                        IROperand* lm = ptfLoadOf(l, e.res());
                        if (lm == (IROperand*)0)
                            return false;
                        IRValue* h = ptfFieldBefore(fn, l, kd + (i64)3 + c, e.res().ty());
                        l.ops().set((u32)0, (Object*)IROperand.useVal(h));
                        }
                    gone.add((Object*)e);
                    }
                }
            else
                return false;
            gone.add((Object*)u);
            }
        gone.add((Object*)x);
        return true;
        }

    final void parTensorFields(IRModule* m)
        {
        if (_ptfMap == (Map*)0 || _ptfMap.count() == (u32)0)
            return;
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            Map* map = fn.parKernel() != (u8)PARK_NONE ? (Map*)_ptfMap.get((Hashable*)fn.name()) : (Map*)0;
            if (map == (Map*)0 || map.count() == (u32)0)
                continue;
            Map* defs = new Map();
            Array* xs = new Array();
            IRValue* me = (IRValue*)fn.params().get((u32)0);
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* n = (IRInsn*)bb.insns().get(i);
                    if (n.res() != (IRValue*)0)
                        defs.set((Hashable*)n.res(), (Object*)n);
                    i64 k = (i64)0;
                    if (ptfIsField(n, me, &k) && map.get((Hashable*)String.withI64(k)) != (Object*)0)
                        xs.add((Object*)n);
                    }
                }
            bool ok = true;
            Array* gone = new Array();
            for (u32 i = (u32)0; i < xs.count() && ok; i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)xs.get(i);
                i64 k = ((IROperand*)x.ops().get((u32)1)).imm();
                Number* kd = (Number*)map.get((Hashable*)String.withI64(k));
                if (!ptfRewrite(fn, x, kd.asI64(), defs, gone))
                    ok = false;
                }
            if (ok)
                for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                    {
                    IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                    Array* keep = new Array();
                    for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                        {
                        IRInsn* n = (IRInsn*)bb.insns().get(i);
                        if (!self.hasInsn(gone, n))
                            keep.add((Object*)n);
                        }
                    bb.insns().removeAll();
                    for (u32 i = (u32)0; i < keep.count(); i = i + (u32)1)
                        bb.insns().add(keep.get(i));
                    }
            _ptfOK.set((Hashable*)fn.name(), (Object*)String.withCString(ok ? "1" : "0"));
            }
        }
    }
