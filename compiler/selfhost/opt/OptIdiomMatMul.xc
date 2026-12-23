// OptIdiomMatMul.xc — the IdiomMatMul pass, ported from src/xtc/ir/XTIROptIdiomMatMul.m.
// One of the files class Opt is split into (2026-11-01), so the split build
// compiles the optimiser side by side; Opt.xc says how the files layer.

#import "Foundation.xc"
#import <Ir>
#import "IrDefs.xc"
#import <IrParse>
#import "Process.xc"
#import "OptDefs.xc"
#import <OptBase>

    class Opt (IdiomMatMul)
    {

    // A matrix-multiply nest goes to the target's kernel. Under `:goal(speed)`
    // an arm64 float nest fuses, kernel or not (matMulContract, #569), so its
    // answer does not depend on the OS, -fno-matmul or which kernel ran. Under
    // accuracy, the default, it is ISO with nothing fused, kernel or not
    // (#844): the checked kernels multiply and then add. As the reference.
    final void idiomMatMul(IRModule* m)
        {
        bool kernel = _profile.matMulPrefix() != (String*)0;
        if (!kernel && !_profile.matMulContract())
            return;
        // The functions with handlers (C++ read with its exception handlers,
        // held out of the other passes) too: a C++ main that allocates its
        // matrices as vectors is one. The rewrite only puts a call that does
        // not throw at the end of the nest's preheader, which ends in a plain
        // Branch, so no unwind edge is touched.
        Array* fns = new Array();
        fns.addAll(m.funcs());
        if (_held != (Array*)0)
            fns.addAll(_held);
        for (u32 f = (u32)0; f < fns.count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)fns.get(f);
            _mmLeft = new Map();
            for (u32 iter = (u32)0; iter < (u32)64; iter = iter + (u32)1)
                {
                if (!recogniseMatMul(fn))
                    break;
                bool speed = _mxHead != (IRBlock*)0 && _mxHead.name() != (String*)0
                             && fn.isSpeedHeader(_mxHead.name());
                if (kernel)
                    {
                    // C's multiply-adds (clang's llvm.fmuladd, read as an FMul
                    // and a `contract` FAdd) go to a kernel only where it fuses
                    // as well: arm64's `_fast` entry. x86-64's kernel multiplies
                    // and then adds, so there such a nest stays a loop, fused.
                    if (!speed && mmAccContract() && _profile.matMulFastSuffix() == (String*)0)
                        {
                        _mmLeft.set((Hashable*)_mmLeftKey, (Object*)_mmLeftKey);
                        continue;
                        }
                    applyMatMul(m, fn);
                    continue;
                    }
                // Left as a loop: fused under speed, and not recognised again.
                if (speed && _profile.matMulContract() && _mxAcc != (IRInsn*)0)
                    _mxAcc.setPred(String.withCString("contract"));
                _mmLeft.set((Hashable*)_mmLeftKey, (Object*)_mmLeftKey);
                }
            _mmLeft = (Map*)0;
            }
        }

    final bool mmIsUse(IROperand* o, IRValue* v)
        {
        return o.kind() == (u8)OPK_USE && o.val() == v;
        }

    // The k loop's FAdd came marked `contract`: C's fused multiply-add.
    final bool mmAccContract(void)
        {
        return _mxAcc != (IRInsn*)0 && _mxAcc.pred() != (String*)0
               && _mxAcc.pred().equals(String.withCString("contract"));
        }

    // The values some instruction, phi or terminator of fn reads.
    final Map* mmUsedMap(IRFunc* fn)
        {
        Map* used = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            mmNoteUses(used, bb.phis());
            mmNoteUses(used, bb.insns());
            if (bb.term() != 0)
                {
                Array* t = new Array();
                t.add((Object*)bb.term());
                mmNoteUses(used, t);
                }
            }
        return used;
        }

    final void mmNoteUses(Map* used, Array* list)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)list.get(i);
            for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != 0)
                    used.set((Hashable*)o.val(), (Object*)o.val());
                }
            }
        }

    // An instruction nothing reads that touches no memory: clang's -O0 IR
    // leaves a local's address taken where the local was (dead-code removes
    // it after this pass). It changes nothing the nest computes.
    final bool mmDead(IRInsn* n)
        {
        return n.memRes() == 0 && n.res() != 0 && _mxUsed != (Map*)0
               && _mxUsed.get((Hashable*)n.res()) == (Object*)0;
        }

    // A base reached through a Bitcast (C++'s `float*` from operator new's
    // `void*`, or from a std::array's address): the Bitcast, else 0.
    final IRInsn* mmBaseCast(IROperand* o, Map* defOf)
        {
        IRInsn* bc = mmDefWith(o, String.withCString("Bitcast"), defOf);
        if (bc == 0 || bc.ops().count() != (u32)1 || ((IROperand*)bc.ops().get((u32)0)).kind() != (u8)OPK_USE)
            return (IRInsn*)0;
        return bc;
        }

    // `AddrOf %slot` of one of fn's frame slots (a C/C++ local array): the
    // same address wherever it is taken.
    final IRInsn* mmSlotAddr(IRFunc* fn, IROperand* o, Map* defOf)
        {
        IRInsn* a = mmDefWith(o, String.withCString("AddrOf"), defOf);
        if (a == 0 || a.ops().count() != (u32)1)
            return (IRInsn*)0;
        IROperand* s = (IROperand*)a.ops().get((u32)0);
        if (s.kind() != (u8)OPK_USE || s.val() == 0)
            return (IRInsn*)0;
        for (u32 i = (u32)0; i < fn.pinned().count(); i = i + (u32)1)
            if (((IRPinned*)fn.pinned().get(i)).val() == s.val())
                return a;
        return (IRInsn*)0;
        }

    // The object a base points into, for telling C's from A's and B's: 1 a
    // global (key: its name), 2 a frame slot (its value), 3 the result of
    // its own operator new call (that value); 0 anything else.
    final u32 mmObject(IRFunc* fn, IROperand* root, Map* defOf, Object** key)
        {
        IRInsn* g = mmGlobalAddr(root, defOf);
        if (g != 0)
            {
            key[0] = (Object*)((IROperand*)g.ops().get((u32)0)).name();
            return (u32)1;
            }
        IRInsn* sl = mmSlotAddr(fn, root, defOf);
        if (sl != 0)
            {
            key[0] = (Object*)((IROperand*)sl.ops().get((u32)0)).val();
            return (u32)2;
            }
        if (root.kind() != (u8)OPK_USE || root.val() == 0)
            return (u32)0;
        IRInsn* c = (IRInsn*)defOf.get((Hashable*)root.val());
        if (c == 0 || (!c.isOp(opCall) && !c.isOp(opInvoke)) || c.res() != root.val() || c.ops().count() < (u32)1)
            return (u32)0;
        IROperand* callee = (IROperand*)c.ops().get((u32)0);
        if (callee.kind() != (u8)OPK_SYM || callee.name() == (String*)0
            || (!callee.name().equals(String.withCString("_Znwm")) && !callee.name().equals(String.withCString("_Znam"))))
            return (u32)0;
        key[0] = (Object*)root.val();
        return (u32)3;
        }

    // Two bases into distinct objects: two globals of different names, two
    // different frame slots, two operator new results (separate allocations
    // while both live), or objects of two different kinds.
    final bool mmDistinct(u32 ka, Object* a, u32 kb, Object* b)
        {
        if (ka == (u32)0 || kb == (u32)0)
            return false;
        if (ka != kb)
            return true;
        if (ka == (u32)1)
            return !((String*)a).equals((String*)b);
        return a != b;
        }

    // The defining insn of a Use operand, when it has the given opcode.
    final IRInsn* mmDefWith(IROperand* o, String* op, Map* defOf)
        {
        if (o.kind() != (u8)OPK_USE || o.val() == 0)
            return (IRInsn*)0;
        Object* d = defOf.get((Hashable*)o.val());
        if (d == 0)
            return (IRInsn*)0;
        IRInsn* n = (IRInsn*)d;
        return n.op().equals(op) ? n : (IRInsn*)0;
        }

    // "Ptr(<ty>,", the prefix of a pointer type to ty.
    static String* mmPtrOf(String* ty)
        {
        String* p = String.withCString("Ptr(");
        p.append(ty);
        p.appendCString(",");
        return p;
        }

    // The same integer width, the other signedness.
    static bool mmOtherSign(String* a, String* b)
        {
        u8* x = a.cString();
        u8* y = b.cString();
        if (a.byteLength() != (u32)3 || b.byteLength() != (u32)3 || x[1] != y[1] || x[2] != y[2])
            return false;
        if (!(x[1] == (u8)'3' && x[2] == (u8)'2') && !(x[1] == (u8)'6' && x[2] == (u8)'4'))
            return false;
        return (x[0] == (u8)'I' && y[0] == (u8)'U') || (x[0] == (u8)'U' && y[0] == (u8)'I');
        }

    // A Bitcast to the integer type fty of a value of the other signedness at
    // the same width, else 0. As the reference.
    final IRInsn* mmSameWidthBitcast(IROperand* o, String* fty, Map* defOf)
        {
        IRInsn* bc = mmDefWith(o, String.withCString("Bitcast"), defOf);
        if (bc == 0 || bc.ops().count() != (u32)1 || bc.res() == 0 || !bc.res().ty().equals(fty))
            return (IRInsn*)0;
        IROperand* src = (IROperand*)bc.ops().get((u32)0);
        if (src.kind() != (u8)OPK_USE || src.val() == 0)
            return (IRInsn*)0;
        IRInsn* def = (IRInsn*)defOf.get((Hashable*)src.val());
        return (def != 0 && def.res() != 0 && mmOtherSign(fty, def.res().ty())) ? bc : (IRInsn*)0;
        }

    // Such a Bitcast of a load (I32 of a U32, U64 of an I64, ...), else 0.
    final IRInsn* mmSameWidthCast(IROperand* o, String* fty, Map* defOf)
        {
        IRInsn* bc = mmSameWidthBitcast(o, fty, defOf);
        if (bc == 0 || mmDefWith((IROperand*)bc.ops().get((u32)0), String.withCString("Load"), defOf) == 0)
            return (IRInsn*)0;
        return bc;
        }

    // A byte load widened to the i32 sum: SExt (i8) or ZExt (u8) of a Load of
    // that type (the int8 kernels, #154). 0: none.
    final IRInsn* mmByteExt(IROperand* o, String* fty, Map* defOf)
        {
        IRInsn* e = mmDefWith(o, String.withCString("SExt"), defOf);
        bool sx = e != (IRInsn*)0;
        if (!sx)
            e = mmDefWith(o, String.withCString("ZExt"), defOf);
        if (e == 0 || e.res() == 0 || !e.res().ty().equals(fty) || e.ops().count() != (u32)1)
            return (IRInsn*)0;
        IRInsn* l = mmDefWith((IROperand*)e.ops().get((u32)0), String.withCString("Load"), defOf);
        if (l == 0 || l.res() == 0 || !IRType.is(l.res().ty(), sx ? tyI8 : tyU8))
            return (IRInsn*)0;
        return e;
        }

    // A bf16 load widened to the f32 sum: `Call @_xt_fpk_unpack(h, 8, 7)` of
    // a Load of U16 (the bf16 kernels, #154; before pack-native makes it a
    // shift). 0: none.
    final IRInsn* mmBf16Unpack(IROperand* o, Map* defOf)
        {
        IRInsn* c = mmDefWith(o, String.withCString("Call"), defOf);
        if (c == 0 || c.res() == 0 || c.ops().count() != (u32)5 || !IRType.is(c.res().ty(), tyF32))
            return (IRInsn*)0;
        IROperand* f = (IROperand*)c.ops().get((u32)0);
        if (f.kind() != (u8)OPK_SYM || f.name() == (String*)0 || !f.name().equals(String.withCString("_xt_fpk_unpack")))
            return (IRInsn*)0;
        i64 e = (i64)0;
        i64 mb = (i64)0;
        if (!self.constValue(defOf, (IROperand*)c.ops().get((u32)2), &e) || e != (i64)8
            || !self.constValue(defOf, (IROperand*)c.ops().get((u32)3), &mb) || mb != (i64)7)
            return (IRInsn*)0;
        IRInsn* l = mmDefWith((IROperand*)c.ops().get((u32)1), String.withCString("Load"), defOf);
        if (l == 0 || l.res() == 0 || !IRType.is(l.res().ty(), tyU16))
            return (IRInsn*)0;
        return c;
        }

    // A use of `Const +0.0` of the given float type (or an ImmF of +0.0).
    final bool mmPlusZero(IROperand* o, Map* defOf, String* fty)
        {
        String* zero = String.withCString("0000000000000000");
        if (o.kind() == (u8)OPK_IMMF)
            return o.fpHex().equals(zero);
        IRInsn* d = mmDefWith(o, String.withCString("Const"), defOf);
        if (d == 0 || d.res() == 0 || !d.res().ty().equals(fty) || d.ops().count() != (u32)1)
            return false;
        IROperand* c = (IROperand*)d.ops().get((u32)0);
        return c.kind() == (u8)OPK_IMMF && c.fpHex().equals(zero);
        }

    // Phi incoming from block b (operands alternate block, value).
    final IROperand* mmIncoming(IRInsn* phi, IRBlock* b)
        {
        for (u32 i = (u32)0; i + (u32)1 < phi.ops().count(); i = i + (u32)2)
            if (((IROperand*)phi.ops().get(i)).blk() == b)
                return (IROperand*)phi.ops().get(i + (u32)1);
        return (IROperand*)0;
        }

    // `x + 1`.
    final bool mmIncOf(IROperand* o, IRValue* x, Map* defOf)
        {
        IRInsn* add = mmDefWith(o, String.withCString("Add"), defOf);
        if (add == 0 || add.ops().count() != (u32)2)
            return false;
        IROperand* a0 = (IROperand*)add.ops().get((u32)0);
        IROperand* a1 = (IROperand*)add.ops().get((u32)1);
        i64 one = (i64)0;
        if (mmIsUse(a0, x) && self.constValue(defOf, a1, &one) && one == (i64)1)
            return true;
        one = (i64)0;
        if (mmIsUse(a1, x) && self.constValue(defOf, a0, &one) && one == (i64)1)
            return true;
        return false;
        }

    // `AddrOf @g` of a global symbol: invariant wherever it is taken.
    final IRInsn* mmGlobalAddr(IROperand* o, Map* defOf)
        {
        IRInsn* a = mmDefWith(o, String.withCString("AddrOf"), defOf);
        if (a == 0 || a.ops().count() != (u32)1 || ((IROperand*)a.ops().get((u32)0)).kind() != (u8)OPK_SYM)
            return (IRInsn*)0;
        return a;
        }

    // Mul(p, q), or Shl(p, #n) — a constant stride that is a power of two.
    final IRInsn* mmScaleOf(IROperand* o, Map* defOf)
        {
        IRInsn* m = mmDefWith(o, String.withCString("Mul"), defOf);
        return m != 0 ? m : mmDefWith(o, String.withCString("Shl"), defOf);
        }
    final IRInsn* mmSplitIndex(IROperand* idx, Map* defOf)
        {
        // clang's `zext nneg` of an I32 index: seen through, and noted, so the
        // caller proves the index expression non-negative (below 2^31, from
        // the counters' bounds and constant strides) before it is the U32
        // index the kernel computes.
        IRInsn* z = mmDefWith(idx, String.withCString("ZExt"), defOf);
        if (z != 0 && z.ops().count() == (u32)1 && ((IROperand*)z.ops().get((u32)0)).kind() == (u8)OPK_USE
            && ((IROperand*)z.ops().get((u32)0)).val() != 0
            && IRType.is(((IROperand*)z.ops().get((u32)0)).val().ty(), tyI32))
            {
            idx = (IROperand*)z.ops().get((u32)0);
            _mxSawZExt = true;
            }
        IRInsn* add = mmDefWith(idx, String.withCString("Add"), defOf);
        if (add == 0 || add.ops().count() != (u32)2)
            return (IRInsn*)0;
        IROperand* a0 = (IROperand*)add.ops().get((u32)0);
        IROperand* a1 = (IROperand*)add.ops().get((u32)1);
        IRInsn* m0 = mmScaleOf(a0, defOf);
        IRInsn* m1 = mmScaleOf(a1, defOf);
        if (m0 != 0 && m0.ops().count() == (u32)2)
            {
            _mxAddend = a1;
            return m0;
            }
        if (m1 != 0 && m1.ops().count() == (u32)2)
            {
            _mxAddend = a0;
            return m1;
            }
        return (IRInsn*)0;
        }

    // Mul(v, other) in either order: the operand that is not v, or 0. For
    // Shl(v, #n) the stride 1 << n, as a U32 immediate; the amount may come
    // narrowed (`i << 9` lowers it as Trunc(ZExt(Const))).
    final IROperand* mmMulOther(IRInsn* mul, IRValue* v, Map* defOf)
        {
        IROperand* a0 = (IROperand*)mul.ops().get((u32)0);
        IROperand* a1 = (IROperand*)mul.ops().get((u32)1);
        if (mul.isOp(opShl))
            {
            i64 n = (i64)0;
            IRInsn* tr = mmDefWith(a1, String.withCString("Trunc"), defOf);
            bool amt = tr != 0 ? self.constValue(defOf, (IROperand*)tr.ops().get((u32)0), &n) : self.constValue(defOf, a1, &n);
            if (mmIsUse(a0, v) && amt && n >= (i64)0 && n < (i64)32)
                return IROperand.immI((i64)1 << n, String.withCString("U32"));
            return (IROperand*)0;
            }
        if (mmIsUse(a0, v) && !mmIsUse(a1, v))
            return a1;
        if (mmIsUse(a1, v) && !mmIsUse(a0, v))
            return a0;
        return (IROperand*)0;
        }

    final Array* mmSuccs(IRBlock* b)
        {
        Array* out = new Array();
        if (b.term() == 0)
            return out;
        for (u32 i = (u32)0; i < b.term().ops().count(); i = i + (u32)1)
            {
            IROperand* o = (IROperand*)b.term().ops().get(i);
            if (o.kind() == (u8)OPK_BLOCK && o.blk() != 0)
                out.add((Object*)o.blk());
            }
        return out;
        }

    final bool mmBranchesTo(IRBlock* b, IRBlock* to)
        {
        IRInsn* t = b.term();
        return t != 0 && t.isOp(opBranch) && t.ops().count() == 1
            && ((IROperand*)t.ops().get((u32)0)).blk() == to;
        }

    // Only loop inits: Consts, ZExts of constants and unread instructions.
    // Where scaled is a counter, also its product with a constant (the row
    // offset i * M that clang hoists into the j loop's preheader).
    final bool mmOnlyConsts(IRBlock* b, Map* defOf, IRValue* scaled)
        {
        for (u32 i = (u32)0; i < b.insns().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)b.insns().get(i);
            if (n.memRes() != 0)
                return false;
            if (n.isOp(opConst) || mmDead(n))
                continue;
            i64 v = (i64)0;
            if (n.isOp(opZExt) && self.constValue(defOf, (IROperand*)n.ops().get(0), &v))
                continue;
            if (scaled != (IRValue*)0 && (n.isOp(opShl) || n.isOp(opMul)) && n.ops().count() == (u32)2
                && mmIsUse((IROperand*)n.ops().get((u32)0), scaled)
                && self.constValue(defOf, (IROperand*)n.ops().get((u32)1), &v))
                continue;
            return false;
            }
        return true;
        }

    // A counted loop header (see the reference's countedHeader).
    final bool mmCountedHeader(IRBlock* H, u32 extraPhis, IRBlock* latch, Map* defOf)
        {
        if (H.phis().count() != (u32)1 + extraPhis || H.insns().count() < (u32)1)
            return false;
        // The guard is the last instruction; anything before it is a constant
        // (a literal bound is materialised in the header: Const, ZExt). Or
        // the compare the CondBranch tests, constants after it (clang's -O1
        // IR hoists the inner loop's inits there).
        IRInsn* guard = (IRInsn*)H.insns().get(H.insns().count() - (u32)1);
        IRInsn* ht = H.term();
        if (ht != 0 && ht.isOp(opCondBranch) && ht.ops().count() == 3)
            for (u32 i = (u32)0; i < H.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)H.insns().get(i);
                if (n.res() != 0 && mmIsUse((IROperand*)ht.ops().get((u32)0), n.res()))
                    guard = n;
                }
        for (u32 i = (u32)0; i < H.insns().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)H.insns().get(i);
            if (n == guard)
                continue;
            if (n.memRes() != 0 || n.res() == 0)
                return false;
            i64 v = (i64)0;
            bool k = n.isOp(opConst) && n.ops().count() == 1
                  && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_IMMI;
            // A float Const only as the sum's init: a j header that is also
            // the k loop's preheader (clang's -O1 IR has no block between).
            bool acc = _mxAccInit != (IRValue*)0 && n.res() == _mxAccInit && n.isOp(opConst)
                       && n.ops().count() == 1 && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_IMMF;
            if (!k && !acc && !mmDead(n) && !(n.isOp(opZExt) && self.constValue(defOf, (IROperand*)n.ops().get(0), &v)))
                return false;
            }
        IRInsn* t = H.term();
        if (!guard.isOp(opICmp) || guard.pred() == 0
            || !guard.pred().equals(String.withCString("ULT")) || guard.ops().count() != (u32)2 || guard.res() == 0)
            return false;
        if (t == 0 || !t.isOp(opCondBranch) || t.ops().count() != 3
            || !mmIsUse((IROperand*)t.ops().get((u32)0), guard.res()))
            return false;
        IRInsn* iv = (IRInsn*)0;
        for (u32 i = (u32)0; i < H.phis().count(); i = i + (u32)1)
            {
            IRInsn* phi = (IRInsn*)H.phis().get(i);
            if (phi.res() != 0 && mmIsUse((IROperand*)guard.ops().get((u32)0), phi.res()))
                iv = phi;
            }
        bool ivI32 = iv != 0 && IRType.is(iv.res().ty(), tyI32);
        if (iv == 0 || (!IRType.is(iv.res().ty(), tyU32) && !ivI32) || iv.ops().count() != 4)
            return false;
        IRBlock* body = ((IROperand*)t.ops().get((u32)1)).blk();
        IRBlock* exitB = ((IROperand*)t.ops().get((u32)2)).blk();
        if (body == 0 || exitB == 0 || body == H || exitB == H)
            return false;
        IRBlock* pre = (IRBlock*)0;
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)2)
            if (((IROperand*)iv.ops().get(i)).blk() != latch)
                pre = ((IROperand*)iv.ops().get(i)).blk();
        if (pre == 0 || mmIncoming(iv, latch) == 0)
            return false;
        // The init is 0, or — where the caller takes a start — any value,
        // which the caller checks is made outside the nest.
        i64 init = (i64)0;
        bool zero = self.constValue(defOf, mmIncoming(iv, pre), &init) && init == (i64)0;
        if (!zero && !_mxTakeStart)
            return false;
        _mxStartOf = zero ? (IROperand*)0 : mmIncoming(iv, pre);
        if (!mmIncOf(mmIncoming(iv, latch), iv.res(), defOf))
            return false;
        // An I32 counter (the C/C++ reader types LLVM's i32 as I32) under the
        // ULT guard, by +1, from 0 (or from a U32 start made outside the nest)
        // and below a bound that fits U32, takes the values [start, bound):
        // the same as a U32 counter's, so the kernel's U32 indexing and the
        // loop's I32 arithmetic agree (the caller proves the indices stay
        // below 2^31).
        if (ivI32 && !mmU32((IROperand*)guard.ops().get((u32)1), defOf))
            return false;
        if (ivI32 && !zero && !(_mxStartOf.kind() == (u8)OPK_USE && _mxStartOf.val() != 0
                              && IRType.is(_mxStartOf.val().ty(), tyU32)))
            return false;
        _mxIvI32 = ivI32;
        _mxIv = iv;
        _mxBound = (IROperand*)guard.ops().get((u32)1);
        _mxBody = body;
        _mxExitOf = exitB;
        _mxPreOf = pre;
        return true;
        }

    final bool mmU32(IROperand* o, Map* defOf)
        {
        i64 v = (i64)0;
        if (constValue(defOf, o, &v))
            return v >= (i64)0 && v <= (i64)$FFFFFFFF;
        return o.kind() == OPK_USE && o.val() != 0 && IRType.is(o.val().ty(), tyU32);
        }

    final bool mmInBlocks(Array* bs, IRBlock* b)
        {
        for (u32 i = (u32)0; i < bs.count(); i = i + (u32)1)
            if ((IRBlock*)bs.get(i) == b)
                return true;
        return false;
        }

    // Defined outside the nest (a parameter has no defining block).
    final bool mmOutside(IROperand* o, Map* defOf, Map* defBlk, Array* nest)
        {
        i64 v = (i64)0;
        if (constValue(defOf, o, &v))
            return true; // a constant is invariant wherever it is spelled
        if (mmGlobalAddr(o, defOf) != 0)
            return true; // so is a global's address; the call takes its own
        if (o.kind() != (u8)OPK_USE || o.val() == 0)
            return false;
        Object* b = defBlk.get((Hashable*)o.val());
        return b == 0 || !mmInBlocks(nest, (IRBlock*)b);
        }

    // Ek / Bk / Ej may hold only these opcodes besides the named memory ops.
    final bool mmOpIn(String* op, u32 set)
        {
        if (op.equals(String.withCString("Const")) || op.equals(String.withCString("ZExt"))
            || op.equals(String.withCString("Add")))
            return true;
        if (set >= (u32)1 && (op.equals(String.withCString("Mul")) || op.equals(String.withCString("ElementAddr"))
                              || op.equals(String.withCString("Shl")) || op.equals(String.withCString("Trunc"))
                              || op.equals(String.withCString("AddrOf"))))
            return true;
        if (set >= (u32)2 && (op.equals(String.withCString("FMul")) || op.equals(String.withCString("FAdd"))))
            return true;
        return false;
        }

    final bool recogniseMatMul(IRFunc* fn)
        {
        Map* defOf = self.defMapAll(fn);
        Map* defBlk = self.defBlockMap(fn);
        _mxUsed = mmUsedMap(fn);
        for (u32 hb = (u32)0; hb < fn.blocks().count(); hb = hb + (u32)1)
            {
            IRBlock* Hk = (IRBlock*)fn.blocks().get(hb);
            if (Hk.phis().count() != (u32)2)
                continue;
            _mxAccInit = (IRValue*)0;
            _mxSawZExt = false;
            // A nest idiomMatMul left as a loop (#569).
            String* leftKey = Hk.name() != (String*)0 ? Hk.name() : String.withFormat("#%u", hb);
            if (_mmLeft != (Map*)0 && _mmLeft.get((Hashable*)leftKey) != (Object*)0)
                continue;
            _mmLeftKey = leftKey;
            Array* hkPreds = self.predsOfBlock(fn, Hk);
            IRBlock* Bk = (IRBlock*)0;
            for (u32 i = (u32)0; i < hkPreds.count(); i = i + (u32)1)
                {
                IRBlock* p = (IRBlock*)hkPreds.get(i);
                if (mmBranchesTo(p, Hk) && p != Hk && mmSuccs(p).count() == (u32)1)
                    {
                    IRInsn* t = Hk.term();
                    if (t != 0 && t.isOp(opCondBranch) && t.ops().count() == 3
                        && ((IROperand*)t.ops().get((u32)1)).blk() == p)
                        Bk = p;
                    }
                }
            if (Bk == 0)
                continue;
            if (!mmCountedHeader(Hk, (u32)1, Bk, defOf) || _mxBody != Bk)
                continue;
            // Any counter of the nest I32: the C/C++ shape, whose indices and
            // bases are proved below.
            bool i32s = _mxIvI32;
            IRInsn* kPhi = _mxIv;
            IROperand* K = _mxBound;
            IRBlock* Ek = _mxExitOf;
            IRBlock* Pk = _mxPreOf;
            if (hkPreds.count() != (u32)2 || self.predsOfBlock(fn, Ek).count() != (u32)1 || Ek.phis().count() != (u32)0
                || Bk.phis().count() != (u32)0)
                continue;
            IRInsn* sPhi = (IRInsn*)Hk.phis().get((u32)0) == kPhi ? (IRInsn*)Hk.phis().get((u32)1)
                                                                   : (IRInsn*)Hk.phis().get((u32)0);
            if (sPhi.res() == 0 || sPhi.ops().count() != (u32)4)
                continue;
            String* fty = sPhi.res().ty();
            bool f64 = IRType.is(fty, tyF64);
            // An integer nest (u32, i32, u64 or i64 elements, Add and Mul)
            // goes to the target's integer kernel, where it has one. As the
            // reference.
            bool isInt = IRType.is(fty, tyU32) || IRType.is(fty, tyI32)
                         || IRType.is(fty, tyU64) || IRType.is(fty, tyI64);
            if (!f64 && !isInt && !IRType.is(fty, tyF32))
                continue;
            // An i32 sum of i8/u8 products goes to the int8 kernel where the
            // target has one (#154); other integer nests need the integer ones.
            bool byteOk = _profile.matMulInt8() && IRType.is(fty, tyI32);
            if (isInt && !_profile.matMulInts() && !byteOk)
                continue;
            if (mmIncoming(sPhi, Pk) == 0 || mmIncoming(sPhi, Bk) == 0)
                continue;
            i64 zero = (i64)0;
            if (isInt ? !(self.constValue(defOf, mmIncoming(sPhi, Pk), &zero) && zero == (i64)0)
                      : !mmPlusZero(mmIncoming(sPhi, Pk), defOf, fty))
                continue;
            IRInsn* fadd = mmDefWith(mmIncoming(sPhi, Bk), String.withCString(isInt ? "Add" : "FAdd"), defOf);
            _mxAcc = fadd != (IRInsn*)0 && fadd.isOp(opFAdd) ? fadd : (IRInsn*)0;
            // An unsigned sum of a mixed-signedness product is added in the
            // signed type: s' = Bitcast(Add(Bitcast(s), Mul)). As the reference.
            IRInsn* sumOut = (IRInsn*)0;
            IRInsn* sumIn = (IRInsn*)0;
            String* mty = fty;
            if (fadd == 0 && isInt)
                {
                sumOut = mmSameWidthBitcast(mmIncoming(sPhi, Bk), fty, defOf);
                fadd = sumOut != 0 ? mmDefWith((IROperand*)sumOut.ops().get((u32)0), String.withCString("Add"), defOf) : (IRInsn*)0;
                if (fadd != 0)
                    mty = fadd.res().ty();
                }
            if (fadd == 0 || fadd.ops().count() != (u32)2 || defBlk.get((Hashable*)fadd.res()) != (Object*)Bk)
                continue;
            if (sumOut != 0 && defBlk.get((Hashable*)sumOut.res()) != (Object*)Bk)
                continue;
            IROperand* prodOp = (IROperand*)0;
            for (u32 q = (u32)0; q < (u32)2 && prodOp == 0; q = q + (u32)1)
                {
                IROperand* sOp = (IROperand*)fadd.ops().get(q);
                IRInsn* inCast = sumOut != 0 ? mmDefWith(sOp, String.withCString("Bitcast"), defOf) : (IRInsn*)0;
                if (inCast != 0 && (inCast.ops().count() != (u32)1 || !inCast.res().ty().equals(mty)))
                    inCast = (IRInsn*)0;
                bool hit = sumOut != 0
                    ? (inCast != 0 && mmIsUse((IROperand*)inCast.ops().get((u32)0), sPhi.res())
                       && defBlk.get((Hashable*)inCast.res()) == (Object*)Bk)
                    : mmIsUse(sOp, sPhi.res());
                if (hit)
                    {
                    prodOp = (IROperand*)fadd.ops().get((u32)1 - q);
                    sumIn = inCast;
                    }
                }
            IRInsn* fmul = prodOp != 0 ? mmDefWith(prodOp, String.withCString(isInt ? "Mul" : "FMul"), defOf) : (IRInsn*)0;
            if (fmul == 0 || fmul.ops().count() != (u32)2 || defBlk.get((Hashable*)fmul.res()) != (Object*)Bk)
                continue;
            // A load of the other signedness at the same width arrives through
            // a Bitcast (u32 x i32): the product's low bits are the same either
            // way, so the nest is the kernel of the sum's type.
            IRInsn* cast0 = isInt ? mmSameWidthCast((IROperand*)fmul.ops().get((u32)0), mty, defOf) : (IRInsn*)0;
            IRInsn* cast1 = isInt ? mmSameWidthCast((IROperand*)fmul.ops().get((u32)1), mty, defOf) : (IRInsn*)0;
            // Both factors byte loads widened to the i32 sum: the int8 kernel,
            // named by each one's signedness (A's first).
            IRInsn* ext0 = byteOk && sumOut == (IRInsn*)0 ? mmByteExt((IROperand*)fmul.ops().get((u32)0), mty, defOf) : (IRInsn*)0;
            IRInsn* ext1 = byteOk && sumOut == (IRInsn*)0 ? mmByteExt((IROperand*)fmul.ops().get((u32)1), mty, defOf) : (IRInsn*)0;
            bool bytes = ext0 != (IRInsn*)0 && ext1 != (IRInsn*)0;
            if (bytes)
                {
                cast0 = ext0;
                cast1 = ext1;
                }
            else if (!_profile.matMulInts() && isInt)
                continue;
            // Both factors bf16 loads widened to the f32 sum: the bf16 kernel.
            // The unpack's value is its operand 1 (0 is the callee).
            bool halves = false;
            if (!isInt && !f64 && _profile.matMulBf16())
                {
                IRInsn* u0 = mmBf16Unpack((IROperand*)fmul.ops().get((u32)0), defOf);
                IRInsn* u1 = mmBf16Unpack((IROperand*)fmul.ops().get((u32)1), defOf);
                if (u0 != (IRInsn*)0 && u1 != (IRInsn*)0)
                    {
                    cast0 = u0;
                    cast1 = u1;
                    halves = true;
                    }
                }
            u32 srcAt = halves ? (u32)1 : (u32)0;
            IRInsn* l0 = mmDefWith(cast0 != 0 ? (IROperand*)cast0.ops().get(srcAt) : (IROperand*)fmul.ops().get((u32)0),
                                   String.withCString("Load"), defOf);
            IRInsn* l1 = mmDefWith(cast1 != 0 ? (IROperand*)cast1.ops().get(srcAt) : (IROperand*)fmul.ops().get((u32)1),
                                   String.withCString("Load"), defOf);
            if (l0 == 0 || l1 == 0 || l0 == l1 || defBlk.get((Hashable*)l0.res()) != (Object*)Bk
                || defBlk.get((Hashable*)l1.res()) != (Object*)Bk)
                continue;
            if ((cast0 != 0 && defBlk.get((Hashable*)cast0.res()) != (Object*)Bk)
                || (cast1 != 0 && defBlk.get((Hashable*)cast1.res()) != (Object*)Bk))
                continue;
            if ((cast0 == 0 && !l0.res().ty().equals(mty)) || (cast1 == 0 && !l1.res().ty().equals(mty)))
                continue;
            IRInsn* ea0 = mmDefWith((IROperand*)l0.ops().get((u32)0), String.withCString("ElementAddr"), defOf);
            IRInsn* ea1 = mmDefWith((IROperand*)l1.ops().get((u32)0), String.withCString("ElementAddr"), defOf);
            if (ea0 == 0 || ea1 == 0 || ea0.ops().count() != (u32)2 || ea1.ops().count() != (u32)2)
                continue;
            IRValue* kv = kPhi.res();
            IRInsn* mul0 = mmSplitIndex((IROperand*)ea0.ops().get((u32)1), defOf);
            IROperand* add0 = _mxAddend;
            if (mul0 == 0)
                continue;
            IRInsn* mul1 = mmSplitIndex((IROperand*)ea1.ops().get((u32)1), defOf);
            IROperand* add1 = _mxAddend;
            if (mul1 == 0)
                continue;
            IRInsn* eaA;
            IRInsn* eaB;
            IRInsn* mulA;
            IRInsn* mulB;
            IRInsn* loadA;
            IRInsn* loadB;
            IROperand* bCol;
            if (mmIsUse(add0, kv) && mmMulOther(mul1, kv, defOf) != 0 && !mmIsUse(add1, kv))
                {
                eaA = ea0; mulA = mul0; loadA = l0;
                eaB = ea1; mulB = mul1; loadB = l1; bCol = add1;
                }
            else if (mmIsUse(add1, kv) && mmMulOther(mul0, kv, defOf) != 0 && !mmIsUse(add0, kv))
                {
                eaA = ea1; mulA = mul1; loadA = l1;
                eaB = ea0; mulB = mul0; loadB = l0; bCol = add0;
                }
            else
                continue;
            IROperand* ldb = mmMulOther(mulB, kv, defOf);
            // A base's Bitcast may sit in the k body (C++: the vector's data
            // pointer cast at each access); its source is checked below.
            IRInsn* bcA = mmBaseCast((IROperand*)eaA.ops().get((u32)0), defOf);
            IRInsn* bcB = mmBaseCast((IROperand*)eaB.ops().get((u32)0), defOf);
            bool bkClean = true;
            for (u32 i = (u32)0; i < Bk.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)Bk.insns().get(i);
                if (n == loadA || n == loadB || (cast0 != 0 && n == cast0) || (cast1 != 0 && n == cast1)
                    || (sumIn != 0 && n == sumIn) || (sumOut != 0 && n == sumOut)
                    || (bcA != 0 && n == bcA) || (bcB != 0 && n == bcB))
                    continue;
                if (n.memRes() != 0 || !mmOpIn(n.op(), (u32)2))
                    {
                    bkClean = false;
                    break;
                    }
                }
            if (!bkClean || !mmBranchesTo(Bk, Hk))
                continue;
            IRInsn* store = (IRInsn*)0;
            bool twoStores = false;
            for (u32 i = (u32)0; i < Ek.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)Ek.insns().get(i);
                if (!n.isOp(opStore))
                    continue;
                if (store != 0)
                    twoStores = true;
                store = n;
                }
            if (twoStores || store == 0 || store.ops().count() != (u32)3
                || !mmIsUse((IROperand*)store.ops().get((u32)1), sPhi.res()))
                continue;
            IRInsn* eaC = mmDefWith((IROperand*)store.ops().get((u32)0), String.withCString("ElementAddr"), defOf);
            if (eaC == 0 || eaC.ops().count() != (u32)2)
                continue;
            IRInsn* mulC = mmSplitIndex((IROperand*)eaC.ops().get((u32)1), defOf);
            IROperand* cCol = _mxAddend;
            if (mulC == 0)
                continue;
            Array* ekS = mmSuccs(Ek);
            IRBlock* Hj = ekS.count() == (u32)1 ? (IRBlock*)ekS.get((u32)0) : (IRBlock*)0;
            if (Hj == 0 || !mmBranchesTo(Ek, Hj))
                continue;
            IRInsn* bcC = mmBaseCast((IROperand*)eaC.ops().get((u32)0), defOf);
            bool ekClean = true;
            for (u32 i = (u32)0; i < Ek.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)Ek.insns().get(i);
                if (n == store || (bcC != 0 && n == bcC))
                    continue;
                if (n.memRes() != 0 || !mmOpIn(n.op(), (u32)1))
                    {
                    ekClean = false;
                    break;
                    }
                }
            if (!ekClean)
                continue;

            // The j header may be the k loop's preheader too (clang's -O1 IR):
            // then it holds the sum's init.
            IROperand* accIn = mmIncoming(sPhi, Pk);
            _mxAccInit = Pk == Hj && accIn.kind() == (u8)OPK_USE ? accIn.val() : (IRValue*)0;
            bool hjOk = mmCountedHeader(Hj, (u32)0, Ek, defOf);
            _mxAccInit = (IRValue*)0;
            if (!hjOk)
                continue;
            i32s = i32s || _mxIvI32;
            IRInsn* jPhi = _mxIv;
            IROperand* N = _mxBound;
            IRBlock* Bj = _mxBody;
            IRBlock* Ej = _mxExitOf;
            IRBlock* Pj = _mxPreOf;
            // No k preheader: the j header branches straight into the k header.
            bool direct = Pk == Hj && Bj == Hk;
            if (!direct && (Bj != Pk || !mmBranchesTo(Bj, Hk) || Bj.phis().count() != (u32)0
                            || self.predsOfBlock(fn, Bj).count() != (u32)1))
                continue;
            if (self.predsOfBlock(fn, Hj).count() != (u32)2 || self.predsOfBlock(fn, Ej).count() != (u32)1
                || Ej.phis().count() != (u32)0)
                continue;
            if (!direct && !mmOnlyConsts(Bj, defOf, (IRValue*)0))
                continue;
            if (!mmIsUse(bCol, jPhi.res()) || !mmIsUse(cCol, jPhi.res()))
                continue;

            Array* ejS = mmSuccs(Ej);
            IRBlock* Hi = ejS.count() == (u32)1 ? (IRBlock*)ejS.get((u32)0) : (IRBlock*)0;
            if (Hi == 0 || !mmBranchesTo(Ej, Hi))
                continue;
            // The i loop may start anywhere: a matrix product in a `par`
            // block runs rows lo..hi of it.
            _mxTakeStart = true;
            bool hiOk = mmCountedHeader(Hi, (u32)0, Ej, defOf);
            _mxTakeStart = false;
            if (!hiOk)
                continue;
            i32s = i32s || _mxIvI32;
            IROperand* iStart = _mxStartOf;
            IRInsn* iPhi = _mxIv;
            IROperand* M = _mxBound;
            IRBlock* Bi = _mxBody;
            IRBlock* Ei = _mxExitOf;
            IRBlock* Pi = _mxPreOf;
            if (Bi != Pj || !mmBranchesTo(Bi, Hj) || Bi.phis().count() != (u32)0 || self.predsOfBlock(fn, Bi).count() != (u32)1
                || self.predsOfBlock(fn, Hi).count() != (u32)2 || self.predsOfBlock(fn, Ei).count() != (u32)1
                || Ei.phis().count() != (u32)0)
                continue;
            if (!mmOnlyConsts(Bi, defOf, iPhi.res()) || !mmBranchesTo(Pi, Hi) || Pi == Hi)
                continue;
            bool ejClean = true;
            for (u32 i = (u32)0; i < Ej.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)Ej.insns().get(i);
                if (!mmDead(n) && (n.memRes() != 0 || !mmOpIn(n.op(), (u32)0)))
                    ejClean = false;
                }
            if (!ejClean)
                continue;
            IRValue* iv = iPhi.res();
            IROperand* lda = mmMulOther(mulA, iv, defOf);
            IROperand* ldc = mmMulOther(mulC, iv, defOf);
            if (lda == 0 || ldc == 0 || ldb == 0)
                continue;

            Array* nest = new Array();
            nest.add((Object*)Hi); nest.add((Object*)Bi); nest.add((Object*)Hj); nest.add((Object*)Bj);
            nest.add((Object*)Hk); nest.add((Object*)Bk); nest.add((Object*)Ek); nest.add((Object*)Ej);
            IROperand* Aop = (IROperand*)eaA.ops().get((u32)0);
            IROperand* Bop = (IROperand*)eaB.ops().get((u32)0);
            IROperand* Cop = (IROperand*)eaC.ops().get((u32)0);
            // In the C/C++ shape a base may be a Bitcast made in the nest (of
            // a value made outside it, or of a global's or a frame slot's
            // address, taken anywhere): the call re-makes it.
            IROperand* rA = i32s && bcA != 0 ? (IROperand*)bcA.ops().get((u32)0) : Aop;
            IROperand* rB = i32s && bcB != 0 ? (IROperand*)bcB.ops().get((u32)0) : Bop;
            IROperand* rC = i32s && bcC != 0 ? (IROperand*)bcC.ops().get((u32)0) : Cop;
            Array* inputs = new Array();
            inputs.add((Object*)M); inputs.add((Object*)N); inputs.add((Object*)K);
            inputs.add((Object*)lda); inputs.add((Object*)ldb); inputs.add((Object*)ldc);
            inputs.add((Object*)rA); inputs.add((Object*)rB); inputs.add((Object*)rC);
            bool inv = true;
            for (u32 i = (u32)0; i < inputs.count(); i = i + (u32)1)
                if (!mmOutside((IROperand*)inputs.get(i), defOf, defBlk, nest)
                    && !(i32s && i >= (u32)6 && mmSlotAddr(fn, (IROperand*)inputs.get(i), defOf) != 0))
                    inv = false;
            if (iStart != 0 && (!mmOutside(iStart, defOf, defBlk, nest) || !mmU32(iStart, defOf)))
                inv = false;
            if (!inv)
                continue;
            bool u32s = true;
            for (u32 i = (u32)0; i < (u32)6; i = i + (u32)1)
                if (!mmU32((IROperand*)inputs.get(i), defOf))
                    u32s = false;
            if (!u32s)
                continue;
            // The three bases point at the element type (A and B at their
            // loads', which differs from C's only in signedness).
            if (eaA.res() == 0 || eaB.res() == 0 || eaC.res() == 0 || !eaA.res().ty().hasPrefix(mmPtrOf(loadA.res().ty()))
                || !eaB.res().ty().hasPrefix(mmPtrOf(loadB.res().ty())) || !eaC.res().ty().hasPrefix(mmPtrOf(fty)))
                continue;
            if ((i32s || _mxSawZExt) && !mmCShapeProved(fn, inputs, defOf))
                continue;
            if (mmEscapes(fn, nest))
                continue;
            bool haveMem = loadA.ops().count() > (u32)1 && ((IROperand*)loadA.ops().get((u32)1)).kind() == (u8)OPK_USE;
            IRValue* mem = haveMem ? ((IROperand*)loadA.ops().get((u32)1)).val() : (IRValue*)0;
            for (u32 i = (u32)0; i < Pi.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)Pi.insns().get(i);
                if (n.memRes() != 0)
                    {
                    mem = n.memRes();
                    haveMem = true;
                    }
                }
            if (!haveMem)
                continue;
            _mxPre = Pi;
            _mxHead = Hi;
            _mxExit = Ei;
            _mmF64 = f64;
            _mmElem = String.withCString(f64 ? "f64" : "f32");
            if (halves)
                _mmElem = String.withCString("bf16");
            else if (bytes)
                {
                IRInsn* extA = loadA == l0 ? cast0 : cast1;
                IRInsn* extB = loadA == l0 ? cast1 : cast0;
                _mmElem = String.withCString(extA.isOp(opSExt) ? "s8" : "u8");
                _mmElem.appendCString(extB.isOp(opSExt) ? "s8" : "u8");
                }
            else if (IRType.is(fty, tyU32))
                _mmElem = String.withCString("u32");
            else if (IRType.is(fty, tyI32))
                _mmElem = String.withCString("i32");
            else if (IRType.is(fty, tyU64))
                _mmElem = String.withCString("u64");
            else if (IRType.is(fty, tyI64))
                _mmElem = String.withCString("i64");
            _mxM = M; _mxN = N; _mxK = K;
            _mxLda = lda; _mxLdb = ldb; _mxLdc = ldc;
            _mxA = Aop; _mxB = Bop; _mxC = Cop;
            _mxAddrA = mmGlobalAddr(rA, defOf);
            _mxAddrB = mmGlobalAddr(rB, defOf);
            _mxAddrC = mmGlobalAddr(rC, defOf);
            if (i32s && _mxAddrA == (IRInsn*)0)
                _mxAddrA = mmSlotAddr(fn, rA, defOf);
            if (i32s && _mxAddrB == (IRInsn*)0)
                _mxAddrB = mmSlotAddr(fn, rB, defOf);
            if (i32s && _mxAddrC == (IRInsn*)0)
                _mxAddrC = mmSlotAddr(fn, rC, defOf);
            _mxCastA = i32s ? bcA : (IRInsn*)0;
            _mxCastB = i32s ? bcB : (IRInsn*)0;
            _mxCastC = i32s ? bcC : (IRInsn*)0;
            _mxStart = iStart;
            _mxPtrTy = eaA.res().ty();
            _mxMem = mem;
            if (_mxConsts == 0)
                _mxConsts = new i64[6];
            for (u32 i = (u32)0; i < (u32)6; i = i + (u32)1)
                {
                i64 v = (i64)0;
                _mxConsts[i] = self.constValue(defOf, (IROperand*)inputs.get(i), &v) ? v : (i64)-1;
                }
            return true;
            }
        return false;
        }

    // The C/C++ shape (I32 counters, I32 indices, clang's `zext nneg`) is
    // the kernel's U32 one only when every index stays below 2^31: then no
    // I32 step wraps and each index is non-negative, so its ZExt (or its
    // I32 value) is the U32 index the kernel computes. With [0, bound)
    // counters the largest is (rows - 1) * stride + cols - 1, so the sizes
    // and strides must be constants. The bases must point into objects the
    // nest provably does not write through A or B: C's object distinct from
    // A's and from B's (globals, frame slots, operator new results).
    final bool mmCShapeProved(IRFunc* fn, Array* inputs, Map* defOf)
        {
        i64* v = new i64[6];
        for (u32 i = (u32)0; i < (u32)6; i = i + (u32)1)
            {
            i64 c = (i64)0;
            if (!self.constValue(defOf, (IROperand*)inputs.get(i), &c) || c < (i64)0 || c >= (i64)$80000000)
                return false;
            v[i] = c;
            }
        i64 lim = (i64)$80000000;
        if (v[0] > (i64)0 && v[1] > (i64)0 && v[2] > (i64)0
            && ((v[0] - (i64)1) * v[3] + v[2] - (i64)1 >= lim || (v[2] - (i64)1) * v[4] + v[1] - (i64)1 >= lim
                || (v[0] - (i64)1) * v[5] + v[1] - (i64)1 >= lim))
            return false;
        Object* oA = (Object*)0;
        Object* oB = (Object*)0;
        Object* oC = (Object*)0;
        u32 kA = mmObject(fn, (IROperand*)inputs.get((u32)6), defOf, &oA);
        u32 kB = mmObject(fn, (IROperand*)inputs.get((u32)7), defOf, &oB);
        u32 kC = mmObject(fn, (IROperand*)inputs.get((u32)8), defOf, &oC);
        return kA != (u32)0 && kB != (u32)0 && mmDistinct(kC, oC, kA, oA) && mmDistinct(kC, oC, kB, oB);
        }

    // A value made in the nest (not memory) read outside it.
    final bool mmEscapes(IRFunc* fn, Array* nest)
        {
        Map* made = new Map();
        for (u32 b = (u32)0; b < nest.count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)nest.get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.phis().get(i);
                if (n.res() != 0)
                    made.set((Hashable*)n.res(), (Object*)n);
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() != 0)
                    made.set((Hashable*)n.res(), (Object*)n);
                }
            }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            if (mmInBlocks(nest, bb))
                continue;
            if (mmReadsAny(bb.phis(), made) || mmReadsAny(bb.insns(), made))
                return true;
            if (bb.term() != 0)
                {
                Array* t = new Array();
                t.add((Object*)bb.term());
                if (mmReadsAny(t, made))
                    return true;
                }
            }
        return false;
        }

    final bool mmReadsAny(Array* list, Map* made)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)list.get(i);
            for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != 0 && made.get((Hashable*)o.val()) != 0)
                    return true;
                }
            }
        return false;
        }

    // A U32 operand as a value in the preheader: a constant (however it is
    // spelled and wherever it is defined) becomes a fresh `Const #v:U32` here.
    final IROperand* mmU32Value(IROperand* o, i64 k)
        {
        if (k < (i64)0)
            return o;
        IRValue* v = new IRValue(String.withCString("U32"));
        IRInsn* c = IRInsn.with(String.withCString("Const"));
        c.setRes(v);
        c.add(IROperand.immI(k, String.withCString("U32")));
        _mxPre.add(c);
        return IROperand.useVal(v);
        }

    final IRValue* mmEmit(String* op, String* ty, IROperand* a, IROperand* b)
        {
        IRValue* v = new IRValue(ty);
        IRInsn* n = IRInsn.with(op);
        n.setRes(v);
        n.add(a);
        if (b != 0)
            n.add(b);
        _mxPre.add(n);
        return v;
        }

    // A base as a value in the preheader: the address re-taken, else the
    // Bitcast's source, else the base as it is; then the Bitcast re-made.
    final IROperand* mmRetake(IRInsn* addr, IRInsn* cast, IROperand* base)
        {
        IROperand* x = addr != 0 ? IROperand.useVal(mmEmit(String.withCString("AddrOf"), addr.res().ty(), (IROperand*)addr.ops().get((u32)0), (IROperand*)0))
                                 : (cast != 0 ? (IROperand*)cast.ops().get((u32)0) : base);
        if (cast != 0)
            x = IROperand.useVal(mmEmit(String.withCString("Bitcast"), cast.res().ty(), x, (IROperand*)0));
        return x;
        }

    final void applyMatMul(IRModule* m, IRFunc* fn)
        {
        // Under speed the nest fuses as the `_fast` kernel does; under accuracy
        // neither fuses (the reference explains).
        bool speed = _mxHead.name() != (String*)0 && fn.isSpeedHeader(_mxHead.name());
        // C's `contract` sum asks for the fused kernel, as speed does.
        bool fused = speed || mmAccContract();
        if (speed && _mxAcc != (IRInsn*)0 && (_profile.matMulPrefix().hasPrefix(String.withCString("__xt_sme_"))
                                              || _profile.matMulPrefix().hasPrefix(String.withCString("__xt_neon_"))
                                              || _profile.matMulPrefix().hasPrefix(String.withCString("__xt_x86_"))))
            _mxAcc.setPred(String.withCString("contract"));
        String* name = new String();
        name.append(_profile.matMulPrefix());
        name.append(_mmElem);
        name.append(_profile.matMulSuffix());
        // Under `:goal(speed)` (the i loop's header was lowered as one), the
        // target's kernel that may skip its exactness check. As the reference.
        // An integer kernel has no check to skip.
        if ((_mmElem.byteAt((u32)0) == (u8)'f' || _mmElem.byteAt((u32)0) == (u8)'b') && _profile.matMulFastSuffix() != (String*)0 && fused)
            name.append(_profile.matMulFastSuffix());
        bool have = false;
        for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
            if (((IRSymbol*)m.syms().get(i)).name().equals(name))
                have = true;
        if (!have)
            m.addSym(IRSymbol.runtime(name));
        String* tyU64 = String.withCString("U64");
        // In the reference's order: value creation order is frame-slot order.
        IROperand* M = mmU32Value(_mxM, _mxConsts[0]);
        // An i loop from `s`: the kernel runs its M - s rows (none when
        // s >= M), from A and C advanced by s rows (below).
        IROperand* S = _mxStart;
        if (S != 0)
            {
            String* tyU = String.withCString("U32");
            IRValue* lt = new IRValue(String.withCString("Bool"));
            IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
            cmp.setRes(lt);
            cmp.setPred(String.withCString("ULT"));
            cmp.add(S);
            cmp.add(M);
            _mxPre.add(cmp);
            IRValue* rows = mmEmit(String.withCString("Sub"), tyU, M, S);
            IRValue* none = mmEmit(String.withCString("Const"), tyU, IROperand.immI((i64)0, tyU), (IROperand*)0);
            IRValue* sel = new IRValue(tyU);
            IRInsn* sn = IRInsn.with(String.withCString("Select"));
            sn.setRes(sel);
            sn.add(IROperand.useVal(lt));
            sn.add(IROperand.useVal(rows));
            sn.add(IROperand.useVal(none));
            _mxPre.add(sn);
            M = IROperand.useVal(sel);
            }
        IROperand* N = mmU32Value(_mxN, _mxConsts[1]);
        IRValue* zm = mmEmit(String.withCString("ZExt"), tyU64, M, (IROperand*)0);
        IRValue* zn = mmEmit(String.withCString("ZExt"), tyU64, N, (IROperand*)0);
        IRValue* sh = mmEmit(String.withCString("Shl"), tyU64, IROperand.useVal(zn), IROperand.immI((i64)32, tyU64));
        IRValue* mn = mmEmit(String.withCString("Or"), tyU64, IROperand.useVal(zm), IROperand.useVal(sh));
        IROperand* K = mmU32Value(_mxK, _mxConsts[2]);
        IROperand* lda = mmU32Value(_mxLda, _mxConsts[3]);
        IROperand* ldb = mmU32Value(_mxLdb, _mxConsts[4]);
        IROperand* ldc = mmU32Value(_mxLdc, _mxConsts[5]);
        // A global's address taken inside the nest is taken again here, A
        // then B then C, so the call reads no value the nest defines.
        // A base's Bitcast made in the nest is made again here after it.
        IROperand* A = mmRetake(_mxAddrA, _mxCastA, _mxA);
        IROperand* B = mmRetake(_mxAddrB, _mxCastB, _mxB);
        IROperand* Cb = mmRetake(_mxAddrC, _mxCastC, _mxC);
        if (S != 0)
            {
            String* u32b = String.withCString("U32");
            IRValue* offA = mmEmit(String.withCString("Mul"), u32b, S, lda);
            A = IROperand.useVal(mmEmit(String.withCString("ElementAddr"), _mxPtrTy, A, IROperand.useVal(offA)));
            IRValue* offC = mmEmit(String.withCString("Mul"), u32b, S, ldc);
            // C's elements are A's, except in an int8 nest: i32 sums of bytes.
            String* cPtr = _mmElem.byteAt((u32)1) == (u8)'8' ? String.withCString("Ptr(I32, unbanked)")
                         : (_mmElem.byteAt((u32)0) == (u8)'b' ? String.withCString("Ptr(F32, unbanked)") : _mxPtrTy);
            Cb = IROperand.useVal(mmEmit(String.withCString("ElementAddr"), cPtr, Cb, IROperand.useVal(offC)));
            }
        // A float nest from row 0 in a module that has the par runtime goes
        // through its matrix driver (ParGemm.xc), given the kernel's address:
        // it calls the kernel on tiles of C, on the par runtime's threads. A
        // nest that starts at a par tile's row is already one thread's share.
        // As the reference.
        bool drive = _mmElem.byteAt((u32)0) == (u8)'f' && S == 0;
        if (drive)
            {
            drive = false;
            // Its symbol is there when the program has the runtime: compiled
            // in (and kept by dead-function-elim for this pass) or in
            // libRuntime.
            for (u32 i = (u32)0; i < m.syms().count(); i = i + (u32)1)
                if (((IRSymbol*)m.syms().get(i)).name().equals(String.withCString("ParGemm$drive")))
                    drive = true;
            }
        IROperand* kaddr = (IROperand*)0;
        IROperand* esz = (IROperand*)0;
        if (drive)
            {
            kaddr = IROperand.useVal(mmEmit(String.withCString("AddrOf"), String.withCString("Ptr(Void, unbanked)"), IROperand.sym(name), (IROperand*)0));
            // The element's bytes; plus 512 (the driver's `vec`, bit 1 above
            // the size) where the kernel is arm64's checked, accuracy entry:
            // the unfused NEON kernel on the cores' own vector units (#844),
            // so the driver sizes its threads and tiles for NEON, not for the
            // matrix unit the fast entry selects. As the reference.
            bool vecK = (name.hasPrefix(String.withCString("__xt_sme_gemm_")) || name.hasPrefix(String.withCString("__xt_neon_gemm_")))
                        && !name.hasSuffix(String.withCString("_fast"));
            esz = mmU32Value(IROperand.immI((i64)0, String.withCString("U32")),
                             (_mmElem.equals(String.withCString("f64")) ? (i64)8 : (i64)4) + (vecK ? (i64)512 : (i64)0));
            }
        IRValue* done = new IRValue(String.withCString("Bool"));
        IRValue* mem = new IRValue(String.withCString("Mem"));
        IRInsn* call = IRInsn.with(String.withCString("Call"));
        call.setRes(done);
        call.setMemRes(mem);
        call.add(IROperand.sym(drive ? String.withCString("ParGemm$drive") : name));
        if (drive)
            call.add(kaddr);
        call.add(A);
        call.add(B);
        call.add(Cb);
        call.add(IROperand.useVal(mn));
        call.add(K);
        call.add(lda);
        call.add(ldb);
        call.add(ldc);
        if (drive)
            call.add(esz);
        call.add(IROperand.useVal(_mxMem));
        call.setCc(String.withCString("CallConv::Standard"));
        _mxPre.add(call);
        IRInsn* br = IRInsn.with(String.withCString("CondBranch"));
        br.add(IROperand.useVal(done));
        br.add(IROperand.block(_mxExit));
        br.add(IROperand.block(_mxHead));
        _mxPre.setTerm(br);
        }
    }
