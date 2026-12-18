// OptOutline.xc — IR outlining: a loop par-propose would wrap becomes a function of its own, and a block the par runtime runs (selfhost only: on for a C file under --par-style=auto, which has no parser scan; for xc with XC_PAR_PROPOSE=outline).
// One of the files class Opt is split into (2026-11-01), so the split build
// compiles the optimiser side by side; Opt.xc says how the files layer.

#import "Foundation.xc"
#import <Ir>
#import "IrDefs.xc"
#import <IrParse>
#import "Process.xc"
#import "OptDefs.xc"
#import <OptBase>
#import <OptInline>
#import <OptVectorizeShapes>
#import <OptDevirt>
#import <OptBoundsElide>
#import <OptBlockMerge>

    class Opt (Outline)
    {

    // ── adjacent C loops fused (#147) ──
    // Two counted loops one after the other (the first's exit block leads
    // straight to the second's header, holding nothing but constants and
    // addresses), over the same range, where every array one writes is
    // touched by the other only at the loop's own index and arrays of
    // different names are known apart, become one loop: the second body
    // after the first in each iteration, its induction variable the first's,
    // its other header values (sums) moved to the first header. Before the
    // outliner, so the merged loop is judged as one; the block it becomes is
    // named after both (cpFuseNames). As xc's parser fuses blocks.

    final void cpFuseLoops(IRModule* m)
        {
        if (optNoParFuse())
            return;
        Array* stems = self.parKernelStems(m);
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            if (fn.blocks().count() == (u32)0 || self.parBlockFn(fn, stems) || fn.name().hasPrefix(String.withCString("ParOut$")))
                continue;
            u32 guard = (u32)0;
            while (guard < (u32)64 && cpFuseOnce(fn))
                guard = guard + (u32)1;
            }
        }

    // A loop of one body block: header H (phis, invariants, a compare, a
    // conditional branch to the body or out), body B (the latch); else 0.
    final bool cpFuseShape(LRCLoop* L)
        {
        if (L.body().count() != (u32)2 || L.pre() == (IRBlock*)0)
            return false;
        IRBlock* H = L.header();
        IRBlock* B = L.latch();
        if (B == H || H.term() == 0 || !H.term().isOp(opCondBranch) || B.term() == 0 || !B.term().isOp(opBranch))
            return false;
        return B.phis().count() == (u32)0;
        }

    // The loop's induction phi: its value from the body is phi + 1. 0 if none.
    final IRInsn* cpFuseIv(LRCLoop* L, Map* defOf)
        {
        IRBlock* H = L.header();
        for (u32 i = (u32)0; i < H.phis().count(); i = i + (u32)1)
            {
            IRInsn* p = (IRInsn*)H.phis().get(i);
            IRValue* next = cpFuseIncoming(p, L.latch());
            IRInsn* d = next != 0 ? (IRInsn*)defOf.get((Hashable*)next) : (IRInsn*)0;
            if (d == 0 || !d.isOp(opAdd) || d.ops().count() != (u32)2)
                continue;
            IROperand* a = (IROperand*)d.ops().get((u32)0);
            if (a.kind() == (u8)OPK_USE && a.val() == p.res() && self.ppConstOne((IROperand*)d.ops().get((u32)1), defOf))
                return p;
            }
        return (IRInsn*)0;
        }

    final IRValue* cpFuseIncoming(IRInsn* phi, IRBlock* from)
        {
        for (u32 i = (u32)0; i + (u32)1 < phi.ops().count(); i = i + (u32)2)
            if (((IROperand*)phi.ops().get(i)).blk() == from)
                return ((IROperand*)phi.ops().get(i + (u32)1)).val();
        return (IRValue*)0;
        }

    // The same value: one value, two constants alike, or the same pure
    // operation (a width change, arithmetic) on values that are the same,
    // a few levels deep.
    final bool cpFuseSame(IRValue* a, IRValue* b, Map* defOf)
        {
        return cpFuseSameAt(a, b, defOf, (u32)0);
        }

    final bool cpFuseSameAt(IRValue* a, IRValue* b, Map* defOf, u32 depth)
        {
        if (a == b)
            return a != 0;
        if (a == 0 || b == 0 || depth > (u32)4)
            return false;
        IRInsn* da = (IRInsn*)defOf.get((Hashable*)a);
        IRInsn* db = (IRInsn*)defOf.get((Hashable*)b);
        if (da == 0 || db == 0 || da.opc() != db.opc() || !da.opHas(OPF_PURE) || da.memRes() != 0
            || a.ty() == (String*)0 || b.ty() == (String*)0 || !a.ty().equals(b.ty()) || da.ops().count() != db.ops().count())
            return false;
        if (da.isOp(opConst))
            return ((IROperand*)da.ops().get((u32)0)).text().equals(((IROperand*)db.ops().get((u32)0)).text());
        if (da.pred() != (String*)0 || db.pred() != (String*)0)
            if (da.pred() == (String*)0 || db.pred() == (String*)0 || !da.pred().equals(db.pred()))
                return false;
        for (u32 k = (u32)0; k < da.ops().count(); k = k + (u32)1)
            {
            IROperand* oa = (IROperand*)da.ops().get(k);
            IROperand* ob = (IROperand*)db.ops().get(k);
            if (oa.kind() != ob.kind())
                return false;
            if (oa.kind() == (u8)OPK_USE)
                {
                if (!cpFuseSameAt(oa.val(), ob.val(), defOf, depth + (u32)1))
                    return false;
                }
            else if (!oa.text().equals(ob.text()))
                return false;
            }
        return true;
        }

    // The header's compare: iv < bound (signed or unsigned), and the bound.
    final IRInsn* cpFuseCmp(LRCLoop* L, IRInsn* iv, Map* defOf)
        {
        IROperand* c = (IROperand*)L.header().term().ops().get((u32)0);
        if (c.kind() != (u8)OPK_USE)
            return (IRInsn*)0;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)c.val());
        if (d == 0 || !d.isOp(opICmp) || d.ops().count() != (u32)2 || d.pred() == (String*)0)
            return (IRInsn*)0;
        if (!d.pred().equals(String.withCString("SLT")) && !d.pred().equals(String.withCString("ULT")))
            return (IRInsn*)0;
        IROperand* a = (IROperand*)d.ops().get((u32)0);
        if (a.kind() != (u8)OPK_USE || a.val() != iv.res())
            return (IRInsn*)0;
        // Out of the loop on false, into the body on true.
        if (((IROperand*)L.header().term().ops().get((u32)1)).blk() != L.latch())
            return (IRInsn*)0;
        return d;
        }

    // Where an access lands: "g:name" a global, "s:k" a frame slot, "v:id"
    // any other pointer (which may be any memory); and whether its index is
    // the loop's variable.
    final String* cpFuseBase(IRValue* addr, IRValue* iv, Map* defOf, bool* atIv)
        {
        *atIv = false;
        _cpElem = cpFuseElemBytes(addr.ty());
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)addr);
        IRValue* base = addr;
        if (d != 0 && d.isOp(opElementAddr) && d.ops().count() == (u32)2)
            {
            IROperand* bo = (IROperand*)d.ops().get((u32)0);
            IROperand* io = (IROperand*)d.ops().get((u32)1);
            if (bo.kind() != (u8)OPK_USE)
                return String.withCString("?");
            base = bo.val();
            *atIv = io.kind() == (u8)OPK_USE && io.val() == iv;
            d = (IRInsn*)defOf.get((Hashable*)base);
            }
        _cpBase = base;
        _cpAddrOf = (IROperand*)0;
        if (d != 0 && d.isOp(opAddrOf) && d.ops().count() == (u32)1)
            {
            IROperand* o = (IROperand*)d.ops().get((u32)0);
            _cpAddrOf = o;
            if (o.kind() == (u8)OPK_SYM)
                return String.withFormat("g:%s", o.name().cString());
            if (o.kind() == (u8)OPK_USE)
                return String.withFormat("s:%u", o.val().pid());
            }
        return String.withFormat("v:%u", base.pid());
        }

    // The bytes of a pointer type's element when it is a plain scalar, else 0.
    final u32 cpFuseElemBytes(String* pt)
        {
        if (pt == (String*)0 || !IRType.isPtr(pt))
            return (u32)0;
        u32 comma = (u32)$FFFFFFFF;
        for (u32 k = pt.byteLength(); k > (u32)0; k = k - (u32)1)
            if (pt.byteAt(k - (u32)1) == (u8)',')
                {
                comma = k - (u32)1;
                break;
                }
        if (comma == (u32)$FFFFFFFF || comma < (u32)4)
            return (u32)0;
        String* et = pt.substringBytes((u32)4, comma - (u32)4);
        if (IRType.isAgg(et) || IRType.isPtr(et))
            return (u32)0;
        return IRType.bytes(et);
        }

    // One body's accesses (key -> bits: 1 read, 2 written, 4 not at the
    // index) into acc; false when it holds anything but pure arithmetic,
    // loads and stores.
    final bool cpFuseScan(IRBlock* B, IRValue* iv, Map* defOf, Map* acc, Map* bases)
        {
        for (u32 i = (u32)0; i < B.insns().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)B.insns().get(i);
            bool load = n.isOp(opLoad);
            bool store = n.isOp(opStore);
            if (!load && !store)
                {
                if (n.memRes() != 0)
                    return false;
                if (!n.opHas(OPF_PURE) && !cpFuseNoTrap(n, defOf))
                    return false;
                continue;
                }
            IROperand* a = (IROperand*)n.ops().get((u32)0);
            if (a.kind() != (u8)OPK_USE)
                return false;
            bool atIv = false;
            _cpBase = (IRValue*)0;
            String* key = cpFuseBase(a.val(), iv, defOf, &atIv);
            if (key.equals(String.withCString("?")))
                return false;
            // A pointer's base and element bytes, for an overlap check (0
            // bytes: none can be made).
            if (_cpBase != (IRValue*)0)
                {
                Number* had = (Number*)bases.get((Hashable*)String.withFormat("%s#", key.cString()));
                u32 es = had != (Number*)0 && had.asU32() != _cpElem ? (u32)0 : _cpElem;
                bases.set((Hashable*)key, (Object*)_cpBase);
                bases.set((Hashable*)String.withFormat("%s#", key.cString()), (Object*)Number.with(es));
                if (_cpAddrOf != (IROperand*)0)
                    bases.set((Hashable*)String.withFormat("%s@", key.cString()), (Object*)_cpAddrOf);
                }
            Number* was = (Number*)acc.get((Hashable*)key);
            u32 bits = (store ? (u32)2 : (u32)1) | (atIv ? (u32)0 : (u32)4);
            acc.set((Hashable*)key, (Object*)Number.with((was != (Number*)0 ? was.asU32() : (u32)0) | bits));
            }
        return true;
        }

    // Why a loop's header carries a value fusing may not take, or 0.
    final String* cpFuseCarries(LRCLoop* L, IRInsn* iv, Map* defOf)
        {
        IRBlock* H = L.header();
        for (u32 i = (u32)0; i < H.phis().count(); i = i + (u32)1)
            {
            IRInsn* p = (IRInsn*)H.phis().get(i);
            if (p == iv || p.res() == 0)
                continue;
            String* t = p.res().ty();
            if (t.hasPrefix(String.withCString("F")))
                return String.withCString("a loop sums floating-point values");
            if (!t.hasPrefix(String.withCString("I")) && !t.hasPrefix(String.withCString("U")))
                return String.withCString("a loop carries a value from one iteration to the next");
            IRValue* next = cpFuseIncoming(p, L.latch());
            IRInsn* d = next != 0 ? (IRInsn*)defOf.get((Hashable*)next) : (IRInsn*)0;
            bool assoc = d != 0 && (d.isOp(opAdd) || d.isOp(opMul) || d.isOp(opAnd) || d.isOp(opOr) || d.isOp(opXor))
                         && d.ops().count() == (u32)2;
            bool usesPhi = false;
            if (assoc)
                for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)d.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() == p.res())
                        usesPhi = true;
                    }
            if (!usesPhi)
                return String.withCString("a loop carries a value from one iteration to the next");
            }
        return (String*)0;
        }

    // An access map holds a store not at the index.
    final bool cpFuseScatters(Map* acc)
        {
        Array* names = acc.allKeys();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            u32 bits = ((Number*)acc.get((Hashable*)names.get(i))).asU32();
            if ((bits & (u32)6) == (u32)6)
                return true;
            }
        return false;
        }

    // A division that cannot trap: a float one, or an integer one by a
    // constant other than 0 (and, signed, other than -1).
    final bool cpFuseNoTrap(IRInsn* n, Map* defOf)
        {
        if (n.isOp(opFDiv))
            return true;
        if (!n.isOp(opSDiv) && !n.isOp(opUDiv) && !n.isOp(opSRem) && !n.isOp(opURem))
            return false;
        if (n.ops().count() != (u32)2)
            return false;
        IROperand* d = (IROperand*)n.ops().get((u32)1);
        if (d.kind() == (u8)OPK_USE)
            {
            IRInsn* c = (IRInsn*)defOf.get((Hashable*)d.val());
            if (c == 0 || !c.isOp(opConst) || c.ops().count() == (u32)0)
                return false;
            d = (IROperand*)c.ops().get((u32)0);
            }
        if (d.kind() != (u8)OPK_IMMI || d.imm() == (i64)0)
            return false;
        return d.imm() != (i64)-1 || n.isOp(opUDiv) || n.isOp(opURem);
        }

    // Each array one body writes that the other touches: touched only at
    // the index, by both, and every other array either touches known apart.
    final String* cpFuseArrays(Map* wr, Map* other, Array* pairs)
        {
        Array* names = wr.allKeys();
        Array* onames = other.allKeys();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* x = (String*)names.get(i);
            u32 bw = ((Number*)wr.get((Hashable*)x)).asU32();
            if ((bw & (u32)2) == (u32)0)
                continue;
            Number* o = (Number*)other.get((Hashable*)x);
            if (o != (Number*)0 && ((bw | o.asU32()) & (u32)4) != (u32)0)
                return String.withCString("an array is written by one and used at another index by the other");
            for (u32 j = (u32)0; j < onames.count(); j = j + (u32)1)
                {
                String* y = (String*)onames.get(j);
                if (y.equals(x))
                    continue;
                if (!x.hasPrefix(String.withCString("v:")) && !y.hasPrefix(String.withCString("v:")))
                    continue;
                // Both reached only at the index, in both loops: a check that
                // their byte ranges do not overlap can choose (cpFuseVersion).
                Number* xo = (Number*)other.get((Hashable*)x);
                Number* yw = (Number*)wr.get((Hashable*)y);
                Number* yo = (Number*)other.get((Hashable*)y);
                u32 any = bw | (xo != (Number*)0 ? xo.asU32() : (u32)0) | (yw != (Number*)0 ? yw.asU32() : (u32)0)
                          | (yo != (Number*)0 ? yo.asU32() : (u32)0);
                if (pairs == (Array*)0 || (any & (u32)4) != (u32)0)
                    return String.withCString("two arrays may be the same memory");
                String* pr = x.compare(y) < (i8)0 ? String.withFormat("%s|%s", x.cString(), y.cString())
                                                   : String.withFormat("%s|%s", y.cString(), x.cString());
                bool have = false;
                for (u32 k = (u32)0; k < pairs.count(); k = k + (u32)1)
                    if (((String*)pairs.get(k)).equals(pr))
                        have = true;
                if (!have)
                    pairs.add((Object*)pr);
                }
            }
        return (String*)0;
        }

    // Drops from pairs ("x|y", cpFuseArrays) each pair of arrays that cannot
    // be the same memory (#731): one this function allocated, and the other
    // another allocation of this function's, a parameter (made before the
    // call, so not inside an array allocated during it) or a global. Two
    // parameters, or anything loaded, may still be one array and keep the
    // check.
    final void cpFuseProvenPairs(IRFunc* fn, Array* pairs, Map* bases, Map* defOf)
        {
        Map* params = new Map();
        for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
            params.set((Hashable*)fn.params().get(i), fn.params().get(i));
        u32 k = (u32)0;
        while (k < pairs.count())
            {
            String* pr = (String*)pairs.get(k);
            u32 bar = pr.indexOfByte((u8)'|');
            bool apart = false;
            if (bar > (u32)0 && bar < pr.byteLength())
                {
                String* x = pr.substringToByte(bar);
                String* y = pr.substringFromByte(bar + (u32)1);
                bool fx = x.hasPrefix(String.withCString("v:")) && cpIsFresh((IRValue*)bases.get((Hashable*)x), defOf);
                bool fy = y.hasPrefix(String.withCString("v:")) && cpIsFresh((IRValue*)bases.get((Hashable*)y), defOf);
                bool ox = x.hasPrefix(String.withCString("g:"))
                          || (x.hasPrefix(String.withCString("v:")) && params.get((Hashable*)bases.get((Hashable*)x)) != (Object*)0);
                bool oy = y.hasPrefix(String.withCString("g:"))
                          || (y.hasPrefix(String.withCString("v:")) && params.get((Hashable*)bases.get((Hashable*)y)) != (Object*)0);
                apart = bases.get((Hashable*)x) != bases.get((Hashable*)y) && ((fx && (fy || oy)) || (fy && ox));
                }
            if (apart)
                pairs.removeAt(k);
            else
                k = k + (u32)1;
            }
        }

    // The source place a loop is named by: file:line of its first line.
    final String* cpFuseLabel(LRCLoop* L)
        {
        // A loop a block's run became: the block's place.
        if (_cpDeoutPrefixes != (Array*)0 && L.header().name() != (String*)0)
            for (u32 k = (u32)0; k < _cpDeoutPrefixes.count(); k = k + (u32)1)
                {
                String* pfx = (String*)_cpDeoutPrefixes.get(k);
                if (L.header().name().hasPrefix(pfx))
                    return (String*)_cpDeoutLabels.get((Hashable*)pfx);
                }
        IRInsn* at = ppFirstDbg(L);
        if (at == (IRInsn*)0)
            return (String*)0;
        String* path = (String*)IRDbg.files().get(at.dbgFile());
        if (path == (String*)0 || IRDbg.isLibraryPath(path))
            return (String*)0;
        return String.withFormat("%s:%ld", path.lastPathComponent().cString(), (i32)at.dbgLine());
        }

    // A pair whose arrays may overlap, made a choice (#147 3b): E1's
    // constants go before the first loop, the two loops are copied, and a
    // check before them runs the originals (fused next) when no pair of
    // arrays overlaps over [lo, hi), and the copies, as written, when one
    // does. As bounds-version copies a loop. False, and nothing changed,
    // when it cannot be made: a loop value read after them (a sum), a bound
    // not known before the first loop, an array that is not of plain
    // scalars, or a second exit with phis to join.
    final bool cpFuseVersion(IRFunc* fn, LRCLoop* L1, LRCLoop* L2, IRBlock* E1, Array* pairs, Map* bases,
                             Map* defOf, Map* blockOf)
        {
        IRBlock* P1 = L1.pre();
        IRBlock* H1 = L1.header();
        IRBlock* B1 = L1.latch();
        IRBlock* H2 = L2.header();
        IRBlock* B2 = L2.latch();
        IRBlock* X = ((IROperand*)H2.term().ops().get((u32)2)).blk();
        if (P1.term() == 0 || !P1.term().isOp(opBranch) || X == 0 || X.phis().count() != (u32)0
            || self.predsOfBlock(fn, X).count() != (u32)1)
            return false;
        IRInsn* iv1 = cpFuseIv(L1, defOf);
        IRInsn* c1 = cpFuseCmp(L1, iv1, defOf);
        IRValue* lo = cpFuseIncoming(iv1, P1);
        IRValue* hi = ((IROperand*)c1.ops().get((u32)1)).val();
        // The range: known before the first loop, or a constant made there.
        IRBlock* loAt = (IRBlock*)blockOf.get((Hashable*)lo);
        IRBlock* hiAt = (IRBlock*)blockOf.get((Hashable*)hi);
        bool loInside = loAt == H1 || loAt == B1;
        bool hiInside = hiAt == H1 || hiAt == B1;
        if ((loInside && !self.ppConstChain(lo, defOf, (u32)0)) || (hiInside && !self.ppConstChain(hi, defOf, (u32)0)))
            return false;
        // Each array a plain scalar one.
        for (u32 k = (u32)0; k < pairs.count(); k = k + (u32)1)
            {
            String* pr = (String*)pairs.get(k);
            u32 bar = pr.indexOfByte((u8)'|');
            String* x = pr.substringBytes((u32)0, bar);
            String* y = pr.substringFromByte(bar + (u32)1);
            for (u32 q = (u32)0; q < (u32)2; q = q + (u32)1)
                {
                String* key = q == (u32)0 ? x : y;
                Number* es = (Number*)bases.get((Hashable*)String.withFormat("%s#", key.cString()));
                if (bases.get((Hashable*)key) == (Object*)0 || es == (Number*)0 || es.asU32() == (u32)0)
                    return false;
                // A pointer the loops make is known before them only when it
                // is a cast or copy of one from before them (a C pointer cast
                // in the loop).
                if (key.hasPrefix(String.withCString("v:"))
                    && !cpFuseBefore((IRValue*)bases.get((Hashable*)key), defOf, blockOf, H1, B1, H2, B2))
                    return false;
                }
            }
        // No loop value read after them, but their memory, which stays the
        // originals' (as bounds-version leaves it).
        Map* inLoops = new Map();
        inLoops.set((Hashable*)H1, (Object*)H1);
        inLoops.set((Hashable*)B1, (Object*)B1);
        inLoops.set((Hashable*)H2, (Object*)H2);
        inLoops.set((Hashable*)B2, (Object*)B2);
        inLoops.set((Hashable*)E1, (Object*)E1);
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)fn.blocks().get(b);
            if (inLoops.get((Hashable*)ob) != (Object*)0)
                continue;
            if (self.bvUsesLoop(ob, inLoops, blockOf))
                return false;
            }
        // E1's constants first, so both paths have them.
        for (u32 i = (u32)0; i < E1.insns().count(); i = i + (u32)1)
            P1.add((IRInsn*)E1.insns().get(i));
        E1.setInsns(new Array());
        // The check, in P1.
        String* i64t = String.withCString("I64");
        String* bt = String.withCString("Bool");
        IRValue* loV = loInside ? self.ppRemat(P1, lo, defOf) : lo;
        IRValue* hiV = hiInside ? self.ppRemat(P1, hi, defOf) : hi;
        bool sgn = iv1.res().ty().hasPrefix(String.withCString("I"));
        IRValue* lo64 = cpFuseWiden(P1, loV, sgn);
        IRValue* hi64 = cpFuseWiden(P1, hiV, sgn);
        IRValue* ov = self.ppEmit(P1, String.withCString("Const"), bt, IROperand.immI((i64)0, bt), (IROperand*)0, (IROperand*)0);
        for (u32 k = (u32)0; k < pairs.count(); k = k + (u32)1)
            {
            String* pr = (String*)pairs.get(k);
            u32 bar = pr.indexOfByte((u8)'|');
            String* x = pr.substringBytes((u32)0, bar);
            String* y = pr.substringFromByte(bar + (u32)1);
            IRValue* xb = cpFuseBaseIn(P1, x, bases, defOf, blockOf, H1, B1, H2, B2);
            IRValue* yb = cpFuseBaseIn(P1, y, bases, defOf, blockOf, H1, B1, H2, B2);
            IRValue* xlo = cpFuseByteAt(P1, x, xb, bases, lo64);
            IRValue* xhi = cpFuseByteAt(P1, x, xb, bases, hi64);
            IRValue* ylo = cpFuseByteAt(P1, y, yb, bases, lo64);
            IRValue* yhi = cpFuseByteAt(P1, y, yb, bases, hi64);
            IRValue* a = self.ppCmp(P1, String.withCString("ULT"), xlo, yhi);
            IRValue* b2 = self.ppCmp(P1, String.withCString("ULT"), ylo, xhi);
            IRValue* both = self.ppEmit(P1, String.withCString("And"), bt, IROperand.useVal(a), IROperand.useVal(b2), (IROperand*)0);
            ov = self.ppEmit(P1, String.withCString("Or"), bt, IROperand.useVal(ov), IROperand.useVal(both), (IROperand*)0);
            }
        // The copies, as written.
        u32 tag = fn.blocks().count();
        Array* orig = Array.with((Object*)H1, (Object*)B1);
        orig.add((Object*)E1);
        orig.add((Object*)H2);
        orig.add((Object*)B2);
        Map* vmap = new Map();
        Map* bmap = new Map();
        Array* copies = new Array();
        for (u32 b = (u32)0; b < orig.count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)orig.get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                self.dvName(vmap, (IRInsn*)bb.phis().get(i));
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                self.dvName(vmap, (IRInsn*)bb.insns().get(i));
            IRBlock* nb = new IRBlock(String.withFormat("%s_ov%lu", bb.name().cString(), tag));
            bmap.set((Hashable*)bb, (Object*)nb);
            copies.add((Object*)nb);
            }
        IRBlock* pf = new IRBlock(String.withFormat("cpf%lu_fused", tag));
        IRBlock* pa = new IRBlock(String.withFormat("cpf%lu_apart", tag));
        for (u32 b = (u32)0; b < orig.count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)orig.get(b);
            IRBlock* nb = (IRBlock*)bmap.get((Hashable*)bb);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* np = self.dvCloneInsn((IRInsn*)bb.phis().get(i), vmap, bmap);
                for (u32 q = (u32)0; q + (u32)1 < np.ops().count(); q = q + (u32)2)
                    if (((IROperand*)np.ops().get(q)).blk() == P1)
                        np.ops().set(q, (Object*)IROperand.block(pa));
                nb.phis().add(np);
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                nb.add(self.dvCloneInsn((IRInsn*)bb.insns().get(i), vmap, bmap));
            nb.setTerm(self.dvCloneInsn(bb.term(), vmap, bmap));
            }
        // The originals now come from pf.
        for (u32 i = (u32)0; i < H1.phis().count(); i = i + (u32)1)
            {
            IRInsn* ph = (IRInsn*)H1.phis().get(i);
            for (u32 q = (u32)0; q + (u32)1 < ph.ops().count(); q = q + (u32)2)
                if (((IROperand*)ph.ops().get(q)).blk() == P1)
                    ph.ops().set(q, (Object*)IROperand.block(pf));
            }
        IRInsn* tf = IRInsn.with(String.withCString("Branch"));
        tf.add(IROperand.block(H1));
        pf.setTerm(tf);
        IRInsn* ta = IRInsn.with(String.withCString("Branch"));
        ta.add(IROperand.block((IRBlock*)bmap.get((Hashable*)H1)));
        pa.setTerm(ta);
        IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
        cb.add(IROperand.useVal(ov));
        cb.add(IROperand.block(pa));
        cb.add(IROperand.block(pf));
        cb.copyDbg(P1.term());
        P1.setTerm(cb);
        // In after P1, the paths and the copies; each loop leaves for X.
        u32 at = (u32)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            if (fn.blocks().get(b) == (Object*)P1)
                at = b + (u32)1;
        fn.blocks().insert(at, (Object*)pa);
        fn.blocks().insert(at, (Object*)pf);
        for (u32 b = (u32)0; b < copies.count(); b = b + (u32)1)
            fn.blocks().add(copies.get(b));
        for (u32 k = (u32)0; k < fn.blocks().count(); k = k + (u32)1)
            ((IRBlock*)fn.blocks().get(k)).setBix(k);
        _cpFuseChecked.set((Hashable*)H1, (Object*)H1);
        _cpFuseCopies.set(bmap.get((Hashable*)H1), (Object*)H1);
        _cpFuseCopies.set(bmap.get((Hashable*)H2), (Object*)H2);
        return true;
        }

    // v is to be had before the loops: defined outside them, or a cast or
    // copy there of a value defined outside them.
    final bool cpFuseBefore(IRValue* v, Map* defOf, Map* blockOf, IRBlock* H1, IRBlock* B1, IRBlock* H2, IRBlock* B2)
        {
        IRBlock* at = (IRBlock*)blockOf.get((Hashable*)v);
        if (at != H1 && at != B1 && at != H2 && at != B2)
            return true;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == 0 || d.ops().count() != (u32)1 || !(d.isOp(opBitcast) || d.isOp(opCopy)))
            return false;
        IROperand* o = (IROperand*)d.ops().get((u32)0);
        if (o.kind() != (u8)OPK_USE)
            return false;
        IRBlock* oat = (IRBlock*)blockOf.get((Hashable*)o.val());
        return oat != H1 && oat != B1 && oat != H2 && oat != B2;
        }

    // Array key's base, as a value P can use: a global's or a frame slot's
    // address taken in P, a cast made again in P, or the pointer itself.
    final IRValue* cpFuseBaseIn(IRBlock* P, String* key, Map* bases, Map* defOf, Map* blockOf,
                                IRBlock* H1, IRBlock* B1, IRBlock* H2, IRBlock* B2)
        {
        IRValue* base = (IRValue*)bases.get((Hashable*)key);
        IROperand* addrOf = (IROperand*)bases.get((Hashable*)String.withFormat("%s@", key.cString()));
        if (addrOf != (IROperand*)0)
            return self.ppEmit(P, String.withCString("AddrOf"), base.ty(), addrOf, (IROperand*)0, (IROperand*)0);
        IRBlock* at = (IRBlock*)blockOf.get((Hashable*)base);
        if (at != H1 && at != B1 && at != H2 && at != B2)
            return base;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)base);
        return self.ppEmit(P, d.op(), base.ty(), (IROperand*)d.ops().get((u32)0), (IROperand*)0, (IROperand*)0);
        }

    // v as an I64, signed or not.
    final IRValue* cpFuseWiden(IRBlock* P, IRValue* v, bool sgn)
        {
        if (v.ty().equals(String.withCString("I64")) || v.ty().equals(String.withCString("U64")))
            return v;
        return self.ppEmit(P, sgn ? String.withCString("SExt") : String.withCString("ZExt"), String.withCString("I64"),
                           IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
        }

    // The byte address of element `at` (an I64) of the array `key`: its base
    // as an integer plus at * its element's bytes. A global or a frame
    // slot's base is taken here.
    final IRValue* cpFuseByteAt(IRBlock* P, String* key, IRValue* base, Map* bases, IRValue* at)
        {
        String* i64t = String.withCString("I64");
        Number* es = (Number*)bases.get((Hashable*)String.withFormat("%s#", key.cString()));
        IRValue* bi = self.ppEmit(P, String.withCString("PtrToInt"), i64t, IROperand.useVal(base), (IROperand*)0, (IROperand*)0);
        IRValue* sz = self.ppEmit(P, String.withCString("Const"), i64t, IROperand.immI((i64)es.asU32(), i64t), (IROperand*)0, (IROperand*)0);
        IRValue* off = self.ppEmit(P, String.withCString("Mul"), i64t, IROperand.useVal(at), IROperand.useVal(sz), (IROperand*)0);
        return self.ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(bi), IROperand.useVal(off), (IROperand*)0);
        }

    // The values defined in blocks of `blocks`.
    final bool cpFuseIn(Map* defOf, IRValue* v, Map* blockOf, IRBlock* a, IRBlock* b)
        {
        IRBlock* at = (IRBlock*)blockOf.get((Hashable*)v);
        return at != (IRBlock*)0 && (at == a || at == b);
        }

    // One pair fused in fn; whether one was.
    final bool cpFuseOnce(IRFunc* fn)
        {
        Map* defOf = new Map();
        Map* blockOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.phis().get(i);
                if (n.res() != 0) { defOf.set((Hashable*)n.res(), (Object*)n); blockOf.set((Hashable*)n.res(), (Object*)bb); }
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() != 0) { defOf.set((Hashable*)n.res(), (Object*)n); blockOf.set((Hashable*)n.res(), (Object*)bb); }
                if (n.memRes() != 0) { defOf.set((Hashable*)n.memRes(), (Object*)n); blockOf.set((Hashable*)n.memRes(), (Object*)bb); }
                }
            }
        Array* loops = self.lrcLoops(fn);
        for (u32 i = (u32)0; i < loops.count(); i = i + (u32)1)
            {
            LRCLoop* L1 = (LRCLoop*)loops.get(i);
            if (!cpFuseShape(L1) || _cpFuseCopies.get((Hashable*)L1.header()) != (Object*)0)
                continue;
            if (_cpDeoutPrefixes != (Array*)0 && !cpFusable(L1.header()))
                continue;
            // A loop marked `: serial` stays as written (#727): never fused.
            if (ppSerialLoop(fn, L1))
                continue;
            // The first loop's exit: one block, after nothing but the header,
            // leading straight into another loop's header.
            IRBlock* H1 = L1.header();
            IRBlock* E1 = ((IROperand*)H1.term().ops().get((u32)2)).blk();
            if (E1 == 0 || E1.phis().count() != (u32)0 || E1.term() == 0 || !E1.term().isOp(opBranch)
                || self.predsOfBlock(fn, E1).count() != (u32)1)
                continue;
            IRBlock* H2 = ((IROperand*)E1.term().ops().get((u32)0)).blk();
            LRCLoop* L2 = (LRCLoop*)0;
            for (u32 j = (u32)0; j < loops.count(); j = j + (u32)1)
                if (((LRCLoop*)loops.get(j)).header() == H2)
                    L2 = (LRCLoop*)loops.get(j);
            if (L2 == (LRCLoop*)0 || !cpFuseShape(L2) || L2.pre() != E1 || _cpFuseCopies.get((Hashable*)H2) != (Object*)0)
                continue;
            if (_cpDeoutPrefixes != (Array*)0 && !cpFusable(H2))
                continue;
            if (ppSerialLoop(fn, L2))
                continue;
            String* l1 = cpFuseLabel(L1);
            String* l2 = cpFuseLabel(L2);
            if (l1 == (String*)0 || l2 == (String*)0)
                continue;
            String* n1 = (String*)_cpFuseNames.get((Hashable*)H1);
            if (n1 != (String*)0)
                l1 = n1;
            String* n2 = (String*)_cpFuseNames.get((Hashable*)H2);
            if (n2 != (String*)0)
                l2 = n2;
            Array* pairs = new Array();
            Map* bases = new Map();
            String* why = cpFuseWhy(fn, L1, L2, E1, defOf, blockOf, pairs, bases);
            // Pairs that provably are not the same memory need no check (#731).
            if (why == (String*)0 && pairs.count() > (u32)0)
                cpFuseProvenPairs(fn, pairs, bases, defOf);
            // Arrays that may overlap: the pair is copied, and a check before
            // it runs the fused loop when they do not and the copy, as
            // written, when they do. Then (the next round) the fusing.
            bool checked = _cpFuseChecked.get((Hashable*)H1) != (Object*)0;
            if (why == (String*)0 && pairs.count() > (u32)0 && !checked)
                {
                if (cpFuseVersion(fn, L1, L2, E1, pairs, bases, defOf, blockOf))
                    return true;
                why = String.withCString("two arrays may be the same memory, and a check cannot choose");
                }
            if (why != (String*)0)
                {
                // Said once: the search runs again after each merge.
                String* pair = String.withFormat("apart|%s", l1.cString());
                if (_cpFuseNames.get((Hashable*)pair) != (Object*)0)
                    continue;
                _cpFuseNames.set((Hashable*)pair, (Object*)pair);
                if (optWarnParAuto())
                    Stdio.error(String.withFormat("%s: warning: the loops at '%s' and '%s' run apart: %s\n",
                                                  cpFuseWhere(L1).cString(), l1.cString(), l2.cString(), why.cString()));
                continue;
                }
            if (optWarnParAuto())
                Stdio.error(String.withFormat("%s: warning: the loops at '%s' and '%s' run as one block (--par-style)%s\n",
                                              cpFuseWhere(L1).cString(), l1.cString(), l2.cString(),
                                              checked ? ", when their arrays do not overlap" : ""));
            cpFuseMerge(fn, L1, L2, E1, defOf);
            _cpFuseNames.set((Hashable*)H1, (Object*)String.withFormat("%s+%s", l1.cString(), l2.cString()));
            return true;
            }
        return false;
        }

    final String* cpFuseWhere(LRCLoop* L)
        {
        IRInsn* at = ppFirstDbg(L);
        String* path = at != (IRInsn*)0 ? (String*)IRDbg.files().get(at.dbgFile()) : (String*)0;
        if (path == (String*)0)
            return String.withCString("?");
        return String.withFormat("%s:%ld:%ld", path.cString(), (i32)at.dbgLine(), (i32)at.dbgCol());
        }

    // Why the two loops may not run as one, or 0.
    final String* cpFuseWhy(IRFunc* fn, LRCLoop* L1, LRCLoop* L2, IRBlock* E1, Map* defOf, Map* blockOf,
                            Array* pairs, Map* bases)
        {
        IRBlock* H1 = L1.header();
        IRBlock* B1 = L1.latch();
        IRBlock* H2 = L2.header();
        IRBlock* B2 = L2.latch();
        IRInsn* iv1 = cpFuseIv(L1, defOf);
        IRInsn* iv2 = cpFuseIv(L2, defOf);
        if (iv1 == 0 || iv2 == 0)
            return String.withCString("a loop is not counted by one");
        if (!iv1.res().ty().equals(iv2.res().ty()))
            return String.withCString("their loop variables have different types");
        IRInsn* c1 = cpFuseCmp(L1, iv1, defOf);
        IRInsn* c2 = cpFuseCmp(L2, iv2, defOf);
        if (c1 == 0 || c2 == 0 || !c1.pred().equals(c2.pred()))
            return String.withCString("a loop's test is not its variable below a bound");
        IRValue* b1 = ((IROperand*)c1.ops().get((u32)1)).val();
        IRValue* b2 = ((IROperand*)c2.ops().get((u32)1)).val();
        if (!cpFuseSame(cpFuseIncoming(iv1, L1.pre()), cpFuseIncoming(iv2, E1), defOf) || !cpFuseSame(b1, b2, defOf))
            return String.withCString("their ranges differ");
        // The bound of the second must hold before the first starts.
        if (cpFuseIn(defOf, b2, blockOf, H1, B1))
            return String.withCString("their ranges differ");
        // Between them: constants and addresses only, which can go first.
        for (u32 i = (u32)0; i < E1.insns().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)E1.insns().get(i);
            if (!n.opHas(OPF_PURE) || n.memRes() != 0)
                return String.withCString("there is code between them");
            for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() == (u8)OPK_USE && cpFuseIn(defOf, o.val(), blockOf, H1, B1))
                    return String.withCString("there is code between them");
                }
            }
        // The second header: its variable, its sums, invariants, its test.
        for (u32 i = (u32)0; i < H2.insns().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)H2.insns().get(i);
            if (n == c2)
                continue;
            if (!n.opHas(OPF_PURE) || n.memRes() != 0 || n.res() == 0 || cpFuseUsedOutside(fn, n.res(), H2))
                return String.withCString("the second loop's test does more than test");
            }
        for (u32 i = (u32)0; i < H2.phis().count(); i = i + (u32)1)
            {
            IRInsn* p = (IRInsn*)H2.phis().get(i);
            if (p == iv2)
                continue;
            IRValue* init = cpFuseIncoming(p, E1);
            if (init == 0 || cpFuseIn(defOf, init, blockOf, H1, B1))
                return String.withCString("the second uses what the first computes");
            }
        // The second body uses nothing the first computes but memory.
        for (u32 i = (u32)0; i < B2.insns().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)B2.insns().get(i);
            for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() != (u8)OPK_USE || !cpFuseIn(defOf, o.val(), blockOf, H1, B1))
                    continue;
                IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
                if (d == 0 || d.memRes() != o.val())
                    return String.withCString("the second uses what the first computes");
                }
            }
        // What each loop carries from one iteration to the next: its
        // variable, and integer sums (+ * & | ^ of the header value) the
        // outliner splits. A float sum (a block only under :goal(speed)) or
        // any other carried value keeps the loop apart, so a loop that would
        // be a block does not become serial in the merge.
        String* carry = cpFuseCarries(L1, iv1, defOf);
        if (carry == (String*)0)
            carry = cpFuseCarries(L2, iv2, defOf);
        if (carry != (String*)0)
            return carry;
        // A loop of doubles stays itself, as an xc block does: a GPU without
        // doubles would run neither part of the fused loop.
        if (cpFuseDouble(H1) || cpFuseDouble(B1) || cpFuseDouble(H2) || cpFuseDouble(B2))
            return String.withCString("a loop uses double");
        Map* a1 = new Map();
        Map* a2 = new Map();
        if (!cpFuseScan(B1, iv1.res(), defOf, a1, bases) || !cpFuseScan(B2, iv2.res(), defOf, a2, bases))
            return String.withCString("a body calls a function or reaches memory another way");
        // A loop that stores elsewhere than at its index (a histogram, a
        // scatter, a value carried between iterations) stays itself: the
        // outliner judges such a loop by what it stores, and fused with
        // others it would make them all serial.
        if (cpFuseScatters(a1) || cpFuseScatters(a2))
            return String.withCString("a loop stores elsewhere than at its index");
        String* why = cpFuseArrays(a1, a2, pairs);
        if (why == (String*)0)
            why = cpFuseArrays(a2, a1, pairs);
        return why;
        }

    // Any value of the block is a double.
    final bool cpFuseDouble(IRBlock* B)
        {
        for (u32 i = (u32)0; i < B.phis().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)B.phis().get(i);
            if (n.res() != 0 && n.res().ty().equals(String.withCString("F64")))
                return true;
            }
        for (u32 i = (u32)0; i < B.insns().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)B.insns().get(i);
            if (n.res() != 0 && n.res().ty().equals(String.withCString("F64")))
                return true;
            }
        return false;
        }

    // v is used outside block H.
    final bool cpFuseUsedOutside(IRFunc* fn, IRValue* v, IRBlock* H)
        {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            if (bb == H)
                continue;
            if (cpFuseUses(bb.phis(), v) || cpFuseUses(bb.insns(), v))
                return true;
            if (bb.term() != 0 && cpFuseUsesOne(bb.term(), v))
                return true;
            }
        return false;
        }

    final bool cpFuseUses(Array* insns, IRValue* v)
        {
        for (u32 i = (u32)0; i < insns.count(); i = i + (u32)1)
            if (cpFuseUsesOne((IRInsn*)insns.get(i), v))
                return true;
        return false;
        }

    final bool cpFuseUsesOne(IRInsn* n, IRValue* v)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() == v)
                return true;
            }
        return false;
        }

    // The merge: E1's constants before the first loop, the second body in
    // the first's, the second's variable the first's, its other phis moved
    // to the first header, and the exit straight on.
    final void cpFuseMerge(IRFunc* fn, LRCLoop* L1, LRCLoop* L2, IRBlock* E1, Map* defOf)
        {
        IRBlock* P1 = L1.pre();
        IRBlock* H1 = L1.header();
        IRBlock* B1 = L1.latch();
        IRBlock* H2 = L2.header();
        IRBlock* B2 = L2.latch();
        IRInsn* iv1 = cpFuseIv(L1, defOf);
        IRInsn* iv2 = cpFuseIv(L2, defOf);
        IRBlock* E2 = ((IROperand*)H2.term().ops().get((u32)2)).blk();
        // E1's instructions first.
        for (u32 i = (u32)0; i < E1.insns().count(); i = i + (u32)1)
            P1.add((IRInsn*)E1.insns().get(i));
        E1.setInsns(new Array());
        // The second body into the first (its step, now the first's, unused).
        for (u32 i = (u32)0; i < B2.insns().count(); i = i + (u32)1)
            {
            B1.add((IRInsn*)B2.insns().get(i));
            }
        // The second header's other phis, now the first's: in from before
        // the first loop and from its body.
        Array* keep = new Array();
        for (u32 i = (u32)0; i < H1.phis().count(); i = i + (u32)1)
            keep.add(H1.phis().get(i));
        for (u32 i = (u32)0; i < H2.phis().count(); i = i + (u32)1)
            {
            IRInsn* p = (IRInsn*)H2.phis().get(i);
            if (p == iv2)
                continue;
            for (u32 k = (u32)0; k + (u32)1 < p.ops().count(); k = k + (u32)2)
                {
                IRBlock* from = ((IROperand*)p.ops().get(k)).blk();
                p.ops().set(k, (Object*)IROperand.block(from == E1 ? P1 : B1));
                }
            keep.add((Object*)p);
            }
        H1.setPhis(keep);
        // The second variable is the first.
        self.rewriteUsesTo(fn, iv2.res(), IROperand.useVal(iv1.res()));
        // Out of the loop straight on to what followed the second.
        // E2, reached from the second header alone, is folded into E1 when
        // it has no phis, so the loop after it is next to this one.
        bool fold = E2.phis().count() == (u32)0 && self.predsOfBlock(fn, E2).count() == (u32)1 && E2 != H1;
        if (fold)
            {
            for (u32 i = (u32)0; i < E2.insns().count(); i = i + (u32)1)
                E1.add((IRInsn*)E2.insns().get(i));
            E1.setTerm(E2.term());
            // E2's successors' phis came in from E2: now from E1.
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                    {
                    IRInsn* p = (IRInsn*)bb.phis().get(i);
                    for (u32 k = (u32)0; k + (u32)1 < p.ops().count(); k = k + (u32)2)
                        if (((IROperand*)p.ops().get(k)).blk() == E2)
                            p.ops().set(k, (Object*)IROperand.block(E1));
                    }
                }
            }
        else
            {
            E1.term().ops().set((u32)0, (Object*)IROperand.block(E2));
            for (u32 i = (u32)0; i < E2.phis().count(); i = i + (u32)1)
                {
                IRInsn* p = (IRInsn*)E2.phis().get(i);
                for (u32 k = (u32)0; k + (u32)1 < p.ops().count(); k = k + (u32)2)
                    if (((IROperand*)p.ops().get(k)).blk() == H2)
                        p.ops().set(k, (Object*)IROperand.block(E1));
                }
            }
        for (u32 k = fn.blocks().count(); k > (u32)0; k = k - (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(k - (u32)1);
            if (bb == H2 || bb == B2 || (fold && bb == E2))
                fn.blocks().removeAt(k - (u32)1);
            }
        for (u32 k = (u32)0; k < fn.blocks().count(); k = k + (u32)1)
            ((IRBlock*)fn.blocks().get(k)).setBix(k);
        }

    // ── blocks back into loops (#147) ──
    // A call `Par$run(obj, lo, hi)` on a block whose class is known (its
    // vtable stored into obj just before) made the loop again: lo and hi
    // stored where the block's run reads them, and its run function called
    // directly and inlined. Only pairs inlining made neighbours (cpRecordHomes).
    final bool cpDeOutline(IRModule* m)
        {
        bool made = false;
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            if (fn.blocks().count() == (u32)0 || fn.name().hasPrefix(String.withCString("ParImpl$"))
                || fn.name().hasPrefix(String.withCString("Par$")) || fn.name().hasPrefix(String.withCString("ParDevice$")))
                continue;
            // Adjacent first, then each run made its loop.
            _cpSlowRuns = new Map();
            _cpNoFuse = new Map();
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                u32 g2 = (u32)0;
                while (g2 < (u32)16 && cpReorderPair(m, fn, (IRBlock*)fn.blocks().get(b)))
                    g2 = g2 + (u32)1;
                }
            // The runs to make loops: two next to each other, each a plain
            // element-store loop (no reduction, no call). A run alone keeps
            // its block as the parser made it.
            _cpPicked = new Map();
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i + (u32)1 < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* x = (IRInsn*)bb.insns().get(i);
                    IRInsn* y = (IRInsn*)bb.insns().get(i + (u32)1);
                    if (!cpIsRun(x) || !cpIsRun(y) || _cpSlowRuns.get((Hashable*)x) != (Object*)0
                        || _cpSlowRuns.get((Hashable*)y) != (Object*)0)
                        continue;
                    String* cx = cpClassAny(fn, bb, i, ((IROperand*)x.ops().get((u32)1)).val());
                    String* cy = cpClassAny(fn, bb, i + (u32)1, ((IROperand*)y.ops().get((u32)1)).val());
                    if (cx == (String*)0 || cy == (String*)0 || cpRunWrites(m, cx) == (Map*)0 || cpRunWrites(m, cy) == (Map*)0
                        || cpSameHome(cx, cy) || cpRunSpeed(m, cx) != cpRunSpeed(m, cy))
                        continue;
                    _cpPicked.set((Hashable*)x, (Object*)x);
                    _cpPicked.set((Hashable*)y, (Object*)y);
                    }
                }
            _cpDeoutPrefixes = new Array();
            if (_cpDeoutLabels == (Map*)0) _cpDeoutLabels = new Map();
            u32 guard = (u32)0;
            while (guard < (u32)64 && cpDeOutlineOnce(m, fn))
                guard = guard + (u32)1;
            if (_cpDeoutPrefixes.count() < (u32)2)
                {
                _cpDeoutPrefixes = (Array*)0;
                continue;
                }
            // The loops runs became, next to each other: merged, as C loops.
            self.pruneStaleIncomings(fn);
            while (self.blockMergeOnce(fn)) { }
            if (_cpFuseNames == (Map*)0) _cpFuseNames = new Map();
            if (_cpFuseChecked == (Map*)0) _cpFuseChecked = new Map();
            if (_cpFuseCopies == (Map*)0) _cpFuseCopies = new Map();
            u32 g3 = (u32)0;
            while (g3 < (u32)64 && cpFuseOnce(fn))
                g3 = g3 + (u32)1;
            // Each loop a run became is a block again: the fused one, and
            // the copy a check runs when arrays overlap.
            // Blocks already as written: no "became a block" for them.
            bool warn = optWarnParAuto();
            optSetWarnParAuto(false);
            cpOutlineFromRuns(m, fn);
            optSetWarnParAuto(warn);
            cpDropDeadBlocks(fn);
            _cpDeoutPrefixes = (Array*)0;
            made = true;
            }
        // Their kernels, from the IR, as the C path's blocks get theirs.
        if (made && _ppMade != (Array*)0 && _ppMade.count() > (u32)0 && optParKernelHook() != (ParKernelHook*)0)
            optParKernelHook().print(m, _ppMade);
        return made;
        }

    // The loops fn's runs became, outlined into blocks again, outermost
    // first, each named as its block or blocks were.
    final void cpOutlineFromRuns(IRModule* m, IRFunc* fn)
        {
        _ppModule = m;
        if (_ppMade == (Array*)0) _ppMade = new Array();
        Array* done = new Array();
        for (u32 guard = (u32)0; guard < (u32)32; guard = guard + (u32)1)
            {
            Array* loops = self.lrcLoops(fn);
            LRCLoop* pick = (LRCLoop*)0;
            for (u32 i = (u32)0; i < loops.count() && pick == (LRCLoop*)0; i = i + (u32)1)
                {
                LRCLoop* L = (LRCLoop*)loops.get(i);
                if (!cpFromRun(L.header()) || done.indexOf((Object*)L.header()) != (u32)$FFFFFFFF)
                    continue;
                bool inner = false;
                for (u32 j = (u32)0; j < loops.count() && !inner; j = j + (u32)1)
                    {
                    LRCLoop* M = (LRCLoop*)loops.get(j);
                    // Outermost among the runs' loops: a loop of the
                    // program's around them (a repeat) is no block of theirs.
                    if (M != L && M.header() != L.header() && cpFromRun(M.header())
                        && done.indexOf((Object*)M.header()) == (u32)$FFFFFFFF && self.hasBlock(M.body(), L.header()))
                        inner = true;
                    }
                if (!inner)
                    pick = L;
                }
            if (pick == (LRCLoop*)0)
                return;
            done.add((Object*)pick.header());
            // A loop a block's run became has no line of its own in its
            // header: a line from its body, else its branch.
            IRInsn* at = ppFirstDbg(pick);
            for (u32 b = (u32)0; b < pick.body().count() && at == (IRInsn*)0; b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)pick.body().get(b);
                for (u32 i = (u32)0; i < bb.insns().count() && at == (IRInsn*)0; i = i + (u32)1)
                    if (((IRInsn*)bb.insns().get(i)).hasDbg())
                        at = (IRInsn*)bb.insns().get(i);
                }
            if (_cpFuseNames.get((Hashable*)pick.header()) == (Object*)0)
                {
                String* lab = cpFuseLabel(pick);
                if (lab != (String*)0)
                    _cpFuseNames.set((Hashable*)pick.header(), (Object*)lab);
                }
            String* path = at != (IRInsn*)0 ? (String*)IRDbg.files().get(at.dbgFile()) : (String*)0;
            _ppWarnAt = path != (String*)0 ? String.withFormat("%s:%ld:%ld", path.cString(), (i32)at.dbgLine(), (i32)at.dbgCol())
                                           : optSourceName(fn.name());
            _ppWhere = optSourceName(fn.name());
            String* verdict = ppVerdict(fn, pick);
            if (verdict != (String*)0)
                {
                self.ppWarnAuto(verdict);
                continue;
                }
            ppOutlineLoop(m, fn, pick, at);
            }
        }

    // Two block runs in one block, `Par$run(A)` … `Par$run(B)`, made adjacent
    // (#147 PR 5): what lies between them goes above A when it can only
    // touch memory made between them (allocations, stores into and loads
    // from those new objects, retains, arithmetic), and releases go below B
    // (a longer life is all that changes). Anything else keeps them apart.
    // The memory chain is rethreaded in the new order. True when moved.
    final bool cpReorderPair(IRModule* m, IRFunc* fn, IRBlock* bb)
        {
        Array* runs = new Array();
        for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)bb.insns().get(i);
            if (n.isOp(opCall) && n.ops().count() == (u32)5 && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_SYM
                && ((IROperand*)n.ops().get((u32)0)).name().equals(String.withCString("Par$run"))
                && _cpSlowRuns.get((Hashable*)n) == (Object*)0)
                runs.add((Object*)Number.with(i));
            }
        for (u32 r = (u32)0; r + (u32)1 < runs.count(); r = r + (u32)1)
            {
            u32 ia = ((Number*)runs.get(r)).asU32();
            u32 ib = ((Number*)runs.get(r + (u32)1)).asU32();
            if (ib == ia + (u32)1)
                continue;
            IRInsn* ca = (IRInsn*)bb.insns().get(ia);
            IRInsn* cb = (IRInsn*)bb.insns().get(ib);
            String* clsA = cpDeOutlineClass(bb, ia, ((IROperand*)ca.ops().get((u32)1)).val());
            String* clsB = cpDeOutlineClass(bb, ib, ((IROperand*)cb.ops().get((u32)1)).val());
            if (clsA == (String*)0 || clsB == (String*)0 || cpRunWrites(m, clsB) == (Map*)0 || cpSameHome(clsA, clsB))
                continue;
            // What A writes (field -> element bytes and offsets), for the
            // check a load of an older object moved above A needs; 0: not known.
            Map* aw = cpRunWrites(m, clsA);
            Map* inRegion = new Map();
            for (u32 k = ia; k <= ib; k = k + (u32)1)
                {
                IRInsn* x = (IRInsn*)bb.insns().get(k);
                if (x.res() != 0)
                    inRegion.set((Hashable*)x.res(), (Object*)x);
                }
            Array* checked = new Array();
            // What lies between: up (H) or down (S), or the pair stays.
            Map* fresh = new Map();     // objects made between the runs, and addresses into them
            Array* up = new Array();
            Array* down = new Array();
            bool ok = true;
            for (u32 k = ia + (u32)1; k < ib && ok; k = k + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(k);
                if (n.isOp(opRelease)) { down.add((Object*)n); continue; }
                if (n.isOp(opRetain)) { up.add((Object*)n); continue; }
                if (n.isOp(opCall))
                    {
                    IROperand* c = (IROperand*)n.ops().get((u32)0);
                    if (c.kind() == (u8)OPK_SYM && (c.name().equals(String.withCString("_xtc_alloc_object"))
                        || c.name().hasPrefix(String.withCString("_xtc_new_"))) && n.res() != 0)
                        {
                        fresh.set((Hashable*)n.res(), (Object*)n);
                        up.add((Object*)n);
                        continue;
                        }
                    ok = false;
                    continue;
                    }
                if (n.isOp(opFieldAddr) || n.isOp(opElementAddr))
                    {
                    IROperand* b = (IROperand*)n.ops().get((u32)0);
                    if (b.kind() == (u8)OPK_USE && fresh.get((Hashable*)b.val()) != (Object*)0 && n.res() != 0)
                        fresh.set((Hashable*)n.res(), (Object*)n);
                    up.add((Object*)n);
                    continue;
                    }
                if (n.isOp(opStore) || n.isOp(opLoad))
                    {
                    IROperand* a = (IROperand*)n.ops().get((u32)0);
                    if (a.kind() == (u8)OPK_USE && fresh.get((Hashable*)a.val()) != (Object*)0)
                        {
                        up.add((Object*)n);
                        continue;
                        }
                    // A load of an object made before: above A when a check
                    // before them shows A's stores cannot reach it (else the
                    // pair runs as written).
                    if (n.isOp(opLoad) && aw != (Map*)0 && n.res() != 0 && a.kind() == (u8)OPK_USE
                        && cpAddrBefore(a.val(), inRegion, fresh))
                        {
                        up.add((Object*)n);
                        checked.add((Object*)n);
                        continue;
                        }
                    ok = false;
                    continue;
                    }
                if (n.opHas(OPF_PURE) && n.memRes() == 0)
                    {
                    up.add((Object*)n);
                    continue;
                    }
                ok = false;
                }
            if (!ok)
                continue;
            // Proven apart (#731): no check and no copy as written.
            bool proven = false;
            if (checked.count() > (u32)0 && cpProvenApart(fn, ca, checked, aw))
                {
                checked = new Array();
                proven = true;
                }
            if (checked.count() > (u32)0)
                {
                if (cpReorderChecked(fn, bb, ia, ib, up, down, checked, aw, inRegion))
                    return true;
                continue;
                }
            // The new order: before A, the moved; A; B; the releases; the rest.
            Array* ins = new Array();
            for (u32 k = (u32)0; k < ia; k = k + (u32)1)
                ins.add(bb.insns().get(k));
            IROperand* m0 = (IROperand*)ca.ops().get(ca.ops().count() - (u32)1);
            IRValue* lastB = cb.memRes();
            Array* order = new Array();
            order.addAll(up);
            order.add((Object*)ca);
            order.add((Object*)cb);
            order.addAll(down);
            IROperand* cur = m0;
            for (u32 k = (u32)0; k < order.count(); k = k + (u32)1)
                {
                IRInsn* n = (IRInsn*)order.get(k);
                if (n.memRes() != 0 && n.ops().count() > (u32)0)
                    {
                    IROperand* lm = (IROperand*)n.ops().get(n.ops().count() - (u32)1);
                    if (lm.kind() == (u8)OPK_USE && lm.val() != 0 && lm.val().ty() != (String*)0
                        && IRType.is(lm.val().ty(), tyMem))
                        n.ops().set(n.ops().count() - (u32)1, (Object*)cur);
                    cur = IROperand.useVal(n.memRes());
                    }
                ins.add((Object*)n);
                }
            for (u32 k = ib + (u32)1; k < bb.insns().count(); k = k + (u32)1)
                ins.add(bb.insns().get(k));
            bb.setInsns(ins);
            // What read B's memory reads the last token now.
            if (lastB != 0 && cur.val() != lastB)
                {
                IRInsn* t = bb.term();
                for (u32 k = ia + order.count(); k < ins.count(); k = k + (u32)1)
                    self.replaceUse((IRInsn*)ins.get(k), lastB, cur);
                if (t != 0)
                    self.replaceUse(t, lastB, cur);
                for (u32 b2 = (u32)0; b2 < fn.blocks().count(); b2 = b2 + (u32)1)
                    {
                    IRBlock* ob = (IRBlock*)fn.blocks().get(b2);
                    if (ob == bb)
                        continue;
                    for (u32 k = (u32)0; k < ob.phis().count(); k = k + (u32)1)
                        self.replaceUse((IRInsn*)ob.phis().get(k), lastB, cur);
                    for (u32 k = (u32)0; k < ob.insns().count(); k = k + (u32)1)
                        self.replaceUse((IRInsn*)ob.insns().get(k), lastB, cur);
                    if (ob.term() != 0)
                        self.replaceUse(ob.term(), lastB, cur);
                    }
                }
            // A moved load of a field stored or read before reads that value,
            // as on the checked path's moved side (the proof stands for what
            // A could change); bb alone, so no block after it.
            if (proven)
                cpForwardLoads(fn, bb, new IRBlock(String.withCString("cp_none")), new Array());
            return true;
            }
        return false;
        }

    final bool cpDeOutlineOnce(IRModule* m, IRFunc* fn)
        {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opCall) || n.ops().count() != (u32)5)
                    continue;
                IROperand* c = (IROperand*)n.ops().get((u32)0);
                if (c.kind() != (u8)OPK_SYM || !c.name().equals(String.withCString("Par$run")))
                    continue;
                IROperand* obj = (IROperand*)n.ops().get((u32)1);
                if (obj.kind() != (u8)OPK_USE)
                    continue;
                String* cls = cpDeOutlineClass(bb, i, obj.val());
                // A run in a block of its own (after another run made its
                // loop): its vtable was stored before, in another block.
                for (u32 b2 = (u32)0; b2 < fn.blocks().count() && cls == (String*)0; b2 = b2 + (u32)1)
                    {
                    IRBlock* ob = (IRBlock*)fn.blocks().get(b2);
                    if (ob != bb)
                        cls = cpDeOutlineClass(ob, ob.insns().count(), obj.val());
                    }
                if (cls == (String*)0 || _cpPicked == (Map*)0 || _cpPicked.get((Hashable*)n) == (Object*)0)
                    continue;
                IRFunc* run = self.funcNamed(m, String.withFormat("%s$run", cls.cString()));
                if (run == (IRFunc*)0 || run.blocks().count() == (u32)0 || run.params().count() != (u32)2)
                    continue;
                // What run reads of the object, known here: lo and hi (fields
                // 1 and 2) from the call, each capture from the one store
                // into its field. Read straight from those values once run
                // is inlined, so nothing between two runs loads it back.
                Map* fields = cpDeOutlineFields(fn, obj.val());
                if (fields == (Map*)0)
                    continue;
                fields.set((Hashable*)Number.with((u32)1), n.ops().get((u32)2));
                fields.set((Hashable*)Number.with((u32)2), n.ops().get((u32)3));
                IROperand* mem = (IROperand*)n.ops().get((u32)4);
                Array* pre = new Array();
                IRInsn* call = IRInsn.withOpOf(n);
                call.setCc(n.cc());
                call.copyDbg(n);
                call.add(IROperand.sym(run.name()));
                call.add(obj);
                call.add(mem);
                call.setMemRes(n.memRes());
                Array* ins = new Array();
                for (u32 k = (u32)0; k < i; k = k + (u32)1)
                    ins.add(bb.insns().get(k));
                for (u32 k = (u32)0; k < pre.count(); k = k + (u32)1)
                    ins.add(pre.get(k));
                u32 at = ins.count();
                ins.add((Object*)call);
                for (u32 k = i + (u32)1; k < bb.insns().count(); k = k + (u32)1)
                    ins.add(bb.insns().get(k));
                bb.setInsns(ins);
                u32 tag = fn.blocks().count();
                self.multiBlockInline(m, call, run, fn, bb, at);
                String* pfx = String.withFormat("il%ld_", (i32)tag);
                cpDeOutlineSubst(fn, pfx, obj.val(), fields);
                _cpDeoutPrefixes.add((Object*)pfx);
                if (_cpSlowRuns != (Map*)0 && _cpSlowRuns.get((Hashable*)n) != (Object*)0)
                    _cpNoFuse.set((Hashable*)pfx, (Object*)pfx);
                // Its name in reports and in what auto learns: the block's
                // own (its parName), else its class.
                String* lab = cpBlockName(m, cls);
                _cpDeoutLabels.set((Hashable*)pfx, (Object*)(lab != (String*)0 ? lab : cls));
                return true;
                }
            }
        return false;
        }

    // Each field of obj stored once in fn (index -> the value stored), or 0
    // when a field is stored twice (it is not one value then).
    final Map* cpDeOutlineFields(IRFunc* fn, IRValue* obj)
        {
        Map* defOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)bb.insns().get(i);
                if (x.res() != 0)
                    defOf.set((Hashable*)x.res(), (Object*)x);
                }
            }
        Map* out = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* st = (IRInsn*)bb.insns().get(i);
                if (!st.isOp(opStore) || st.ops().count() < (u32)2)
                    continue;
                IROperand* a = (IROperand*)st.ops().get((u32)0);
                if (a.kind() != (u8)OPK_USE)
                    continue;
                IRInsn* fa = (IRInsn*)defOf.get((Hashable*)a.val());
                if (fa == 0 || !fa.isOp(opFieldAddr) || fa.ops().count() != (u32)2)
                    continue;
                IROperand* fo = (IROperand*)fa.ops().get((u32)0);
                IROperand* fi = (IROperand*)fa.ops().get((u32)1);
                if (fo.kind() != (u8)OPK_USE || fo.val() != obj || fi.kind() != (u8)OPK_IMMI)
                    continue;
                Number* k = Number.with((u32)fi.imm());
                if (out.get((Hashable*)k) != (Object*)0)
                    return (Map*)0;
                out.set((Hashable*)k, st.ops().get((u32)1));
                }
            }
        return out;
        }

    // In the blocks an inline made (named with prefix), each load of a field
    // of obj that fields knows is that value; its memory, what it read.
    final void cpDeOutlineSubst(IRFunc* fn, String* prefix, IRValue* obj, Map* fields)
        {
        Map* defOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)bb.insns().get(i);
                if (x.res() != 0)
                    defOf.set((Hashable*)x.res(), (Object*)x);
                }
            }
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            if (bb.name() == (String*)0 || !bb.name().hasPrefix(prefix))
                continue;
            Array* keep = new Array();
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* ld = (IRInsn*)bb.insns().get(i);
                IROperand* v = (IROperand*)0;
                if (ld.isOp(opLoad) && ld.ops().count() == (u32)2 && ((IROperand*)ld.ops().get((u32)0)).kind() == (u8)OPK_USE)
                    {
                    IRInsn* fa = (IRInsn*)defOf.get((Hashable*)((IROperand*)ld.ops().get((u32)0)).val());
                    if (fa != 0 && fa.isOp(opFieldAddr) && fa.ops().count() == (u32)2)
                        {
                        IROperand* fo = (IROperand*)fa.ops().get((u32)0);
                        IROperand* fi = (IROperand*)fa.ops().get((u32)1);
                        if (fo.kind() == (u8)OPK_USE && fo.val() == obj && fi.kind() == (u8)OPK_IMMI)
                            v = (IROperand*)fields.get((Hashable*)Number.with((u32)fi.imm()));
                        }
                    }
                if (v == (IROperand*)0 || ld.res() == 0 || v.kind() != (u8)OPK_USE || v.val().ty() == (String*)0
                    || !v.val().ty().equals(ld.res().ty()))
                    {
                    keep.add((Object*)ld);
                    continue;
                    }
                self.rewriteUsesTo(fn, ld.res(), v);
                if (ld.memRes() != 0)
                    self.rewriteUsesTo(fn, ld.memRes(), (IROperand*)ld.ops().get((u32)1));
                }
            bb.setInsns(keep);
            }
        }

    // The name block class cls answers parName with (a string constant),
    // or 0.
    final String* cpBlockName(IRModule* m, String* cls)
        {
        String* want = String.withFormat("%s$parName", cls.cString());
        IRFunc* pn = (IRFunc*)0;
        for (u32 f = (u32)0; f < m.funcs().count() && pn == (IRFunc*)0; f = f + (u32)1)
            if (((IRFunc*)m.funcs().get(f)).name().equals(want))
                pn = (IRFunc*)m.funcs().get(f);
        if (pn == (IRFunc*)0 || pn.blocks().count() != (u32)1)
            return (String*)0;
        IRBlock* b = (IRBlock*)pn.blocks().get((u32)0);
        if (b.insns().count() != (u32)1 || !((IRInsn*)b.insns().get((u32)0)).isOp(opAddrOf))
            return (String*)0;
        IROperand* o = (IROperand*)((IRInsn*)b.insns().get((u32)0)).ops().get((u32)0);
        if (o.kind() != (u8)OPK_SYM)
            return (String*)0;
        for (u32 k = (u32)0; k < m.syms().count(); k = k + (u32)1)
            {
            IRSymbol* s = (IRSymbol*)m.syms().get(k);
            if (s.name() == (String*)0 || !s.name().equals(o.name()) || s.bytes() == (Array*)0)
                continue;
            u32 n = (u32)0;
            while (n < s.bytes().count() && n < (u32)255 && ((Number*)s.bytes().get(n)).asU32() != (u32)0)
                n = n + (u32)1;
            u8[256] buf;
            for (u32 i = (u32)0; i < n; i = i + (u32)1)
                buf[i] = (u8)((Number*)s.bytes().get(i)).asU32();
            return String.withBytes(&buf[0], n);
            }
        return (String*)0;
        }

    // The block class of a run's object: its vtable stored before insn i of
    // bb, or anywhere in fn (the store is in an earlier block).
    final String* cpClassAny(IRFunc* fn, IRBlock* bb, u32 i, IRValue* obj)
        {
        String* cls = cpDeOutlineClass(bb, i, obj);
        for (u32 b = (u32)0; b < fn.blocks().count() && cls == (String*)0; b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)fn.blocks().get(b);
            if (ob != bb)
                cls = cpDeOutlineClass(ob, ob.insns().count(), obj);
            }
        return cls;
        }

    // The object an address is into (through field and element addresses)
    // and, for a field, its index (-1 otherwise).
    final IRValue* cpAddrBase(IRValue* a, Map* defOf, i64* field)
        {
        *field = (i64)-1;
        IRValue* at = a;
        for (u32 guard = (u32)0; guard < (u32)4; guard = guard + (u32)1)
            {
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)at);
            if (d == 0 || !(d.isOp(opFieldAddr) || d.isOp(opElementAddr)) || d.ops().count() != (u32)2)
                return at;
            IROperand* b = (IROperand*)d.ops().get((u32)0);
            IROperand* k = (IROperand*)d.ops().get((u32)1);
            if (b.kind() != (u8)OPK_USE)
                return (IRValue*)0;
            if (guard == (u32)0 && d.isOp(opFieldAddr) && k.kind() == (u8)OPK_IMMI)
                *field = k.imm();
            else
                *field = (i64)-2;
            at = b.val();
            }
        return (IRValue*)0;
        }

    // Whether A's element stores provably cannot reach the objects the loads
    // in checked read (#731), so the check before the pair is not needed:
    // every array A writes is one this function allocated, and each load
    // reads a field of a parameter or of another object this function
    // allocated. Two objects alive at once never share memory, and a
    // parameter was made before the call, so it cannot be inside an array
    // allocated during it. Anything else keeps the check.
    final bool cpProvenApart(IRFunc* fn, IRInsn* ca, Array* checked, Map* aw)
        {
        Map* fieldsA = cpDeOutlineFields(fn, ((IROperand*)ca.ops().get((u32)1)).val());
        if (fieldsA == (Map*)0)
            return false;
        Map* defOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < ob.insns().count(); i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)ob.insns().get(i);
                if (x.res() != 0)
                    defOf.set((Hashable*)x.res(), (Object*)x);
                }
            }
        Map* params = new Map();
        for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
            params.set((Hashable*)fn.params().get(i), fn.params().get(i));
        Array* keys = aw.allKeys();
        Array* written = new Array();
        for (u32 k = (u32)0; k < keys.count(); k = k + (u32)1)
            {
            IROperand* cap = (IROperand*)fieldsA.get((Hashable*)keys.get(k));
            if (cap == (IROperand*)0 || cap.kind() != (u8)OPK_USE || cap.val() == (IRValue*)0
                || !cpIsFresh(cap.val(), defOf))
                return false;
            written.add((Object*)cap.val());
            }
        for (u32 q = (u32)0; q < checked.count(); q = q + (u32)1)
            {
            IROperand* a = (IROperand*)((IRInsn*)checked.get(q)).ops().get((u32)0);
            if (a.kind() != (u8)OPK_USE || a.val() == (IRValue*)0)
                return false;
            i64 field = (i64)0;
            IRValue* o = cpAddrBase(a.val(), defOf, &field);
            if (o == (IRValue*)0 || !(params.get((Hashable*)o) != (Object*)0 || cpIsFresh(o, defOf)))
                return false;
            for (u32 w = (u32)0; w < written.count(); w = w + (u32)1)
                if ((IRValue*)written.get(w) == o)
                    return false;
            }
        return true;
        }

    // Whether v is a new object or array this function allocated.
    final bool cpIsFresh(IRValue* v, Map* defOf)
        {
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == 0 || !d.isOp(opCall))
            return false;
        IROperand* c = (IROperand*)d.ops().get((u32)0);
        return c.kind() == (u8)OPK_SYM && (c.name().equals(String.withCString("_xtc_alloc_object"))
               || c.name().hasPrefix(String.withCString("_xtc_new_")));
        }

    // Loads made again on the moved path (#147 PR 5): in bb, then fastB
    // after it, a load of a field read or stored before, with nothing
    // between that could write it (allocations, stores into other new
    // objects, retains and other loads cannot), is that value. A load of
    // an older object is the value too, for writes to a new object cannot
    // reach it. The check before fastB stands for what A could change.
    final void cpForwardLoads(IRFunc* fn, IRBlock* bb, IRBlock* fastB, Array* loads)
        {
        Map* defOf = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < ob.insns().count(); i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)ob.insns().get(i);
                if (x.res() != 0)
                    defOf.set((Hashable*)x.res(), (Object*)x);
                }
            }
        for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
            {
            IRBlock* blk = pass == (u32)0 ? bb : fastB;
            u32 i = (u32)0;
            while (i < blk.insns().count())
                {
                IRInsn* ld = (IRInsn*)blk.insns().get(i);
                IROperand* val = ld.isOp(opLoad) && ld.res() != 0 ? cpForwardOne(ld, blk, i, bb, fastB, defOf) : (IROperand*)0;
                if (val == (IROperand*)0 || val.kind() != (u8)OPK_USE || val.val().ty() == (String*)0
                    || !val.val().ty().equals(ld.res().ty()))
                    {
                    i = i + (u32)1;
                    continue;
                    }
                self.rewriteUsesTo(fn, ld.res(), val);
                if (ld.memRes() != 0)
                    self.rewriteUsesTo(fn, ld.memRes(), (IROperand*)ld.ops().get(ld.ops().count() - (u32)1));
                blk.insns().removeAt(i);
                }
            }
        }

    // The value load ld (insn i of blk) reads, from a store or load before
    // it in blk (and in bb, when blk is fastB), or 0.
    final IROperand* cpForwardOne(IRInsn* ld, IRBlock* blk, u32 i, IRBlock* bb, IRBlock* fastB, Map* defOf)
        {
        IRValue* la = ((IROperand*)ld.ops().get((u32)0)).val();
        i64 lf = (i64)0;
        IRValue* lb = cpAddrBase(la, defOf, &lf);
        if (lb == (IRValue*)0 || lf < (i64)0)
            return (IROperand*)0;
        for (u32 pass = (u32)0; pass < (u32)2; pass = pass + (u32)1)
            {
            IRBlock* in2 = pass == (u32)0 ? blk : bb;
            if (pass == (u32)1 && blk != fastB)
                break;
            u32 k = pass == (u32)0 ? i : in2.insns().count();
            while (k > (u32)0)
                {
                k = k - (u32)1;
                IRInsn* x = (IRInsn*)in2.insns().get(k);
                if (x.isOp(opLoad))
                    {
                    if (x.res() == 0)
                        continue;
                    i64 xf = (i64)0;
                    IRValue* xb = cpAddrBase(((IROperand*)x.ops().get((u32)0)).val(), defOf, &xf);
                    if (xb == lb && xf == lf && x.res().ty() != (String*)0 && x.res().ty().equals(ld.res().ty()))
                        return IROperand.useVal(x.res());
                    continue;
                    }
                if (x.isOp(opStore))
                    {
                    i64 sf = (i64)0;
                    IRValue* sb = cpAddrBase(((IROperand*)x.ops().get((u32)0)).val(), defOf, &sf);
                    if (sb == lb && sf == lf)
                        return (IROperand*)x.ops().get((u32)1);
                    if (sb == lb && sf >= (i64)0)
                        continue;           // another field of the same object
                    if (sb != (IRValue*)0 && sb != lb && cpIsFresh(sb, defOf))
                        continue;           // a new object, which nothing older reaches
                    return (IROperand*)0;
                    }
                if (x.isOp(opCall))
                    {
                    if (x.res() != 0 && cpIsFresh(x.res(), defOf))
                        continue;           // an allocation writes only what it makes
                    return (IROperand*)0;
                    }
                if (x.isOp(opRetain))
                    continue;
                if (x.opHas(OPF_WRITES) || x.isOp(opRelease))
                    return (IROperand*)0;
                }
            }
        return (IROperand*)0;
        }

    // The block objects nothing runs any more (their runs became loops):
    // made, filled and released, never read. Each goes, with its stores,
    // retains and releases, when what it holds is no object (no reference
    // to give back) and its class is a block's (no deinit of the user's).
    final void cpDropDeadBlocks(IRFunc* fn)
        {
        Map* defOf = new Map();
        Array* allocs = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)bb.insns().get(i);
                if (x.res() != 0)
                    defOf.set((Hashable*)x.res(), (Object*)x);
                if (x.isOp(opCall) && x.res() != 0 && ((IROperand*)x.ops().get((u32)0)).kind() == (u8)OPK_SYM
                    && ((IROperand*)x.ops().get((u32)0)).name().equals(String.withCString("_xtc_alloc_object")))
                    allocs.add((Object*)x);
                }
            }
        for (u32 q = (u32)0; q < allocs.count(); q = q + (u32)1)
            {
            IRInsn* al = (IRInsn*)allocs.get(q);
            IRValue* obj = al.res();
            Map* drop = new Map();
            drop.set((Hashable*)al, (Object*)al);
            Map* addrs = new Map();
            bool ok = true;
            String* cls = (String*)0;
            for (u32 b = (u32)0; b < fn.blocks().count() && ok; b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.phis().count() && ok; i = i + (u32)1)
                    if (cpUses((IRInsn*)bb.phis().get(i), obj))
                        ok = false;
                if (bb.term() != 0 && cpUses(bb.term(), obj))
                    ok = false;
                for (u32 i = (u32)0; i < bb.insns().count() && ok; i = i + (u32)1)
                    {
                    IRInsn* x = (IRInsn*)bb.insns().get(i);
                    if (x == al || !cpUses(x, obj))
                        continue;
                    if ((x.isOp(opRetain) || x.isOp(opRelease)) && ((IROperand*)x.ops().get((u32)0)).val() == obj)
                        {
                        drop.set((Hashable*)x, (Object*)x);
                        continue;
                        }
                    if (x.isOp(opFieldAddr) && ((IROperand*)x.ops().get((u32)0)).val() == obj && x.res() != 0)
                        {
                        addrs.set((Hashable*)x.res(), (Object*)x);
                        drop.set((Hashable*)x, (Object*)x);
                        continue;
                        }
                    ok = false;
                    }
                }
            if (!ok)
                continue;
            // Each field address only stored to, never with an object.
            for (u32 b = (u32)0; b < fn.blocks().count() && ok; b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.phis().count() && ok; i = i + (u32)1)
                    {
                    IRInsn* x = (IRInsn*)bb.phis().get(i);
                    for (u32 k = (u32)0; k < x.ops().count() && ok; k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)x.ops().get(k);
                        if (o.kind() == (u8)OPK_USE && addrs.get((Hashable*)o.val()) != (Object*)0)
                            ok = false;
                        }
                    }
                for (u32 i = (u32)0; i < bb.insns().count() && ok; i = i + (u32)1)
                    {
                    IRInsn* x = (IRInsn*)bb.insns().get(i);
                    if (drop.get((Hashable*)x) != (Object*)0)
                        continue;
                    for (u32 k = (u32)0; k < x.ops().count() && ok; k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)x.ops().get(k);
                        if (o.kind() != (u8)OPK_USE || addrs.get((Hashable*)o.val()) == (Object*)0)
                            continue;
                        if (!x.isOp(opStore) || k != (u32)0)
                            {
                            ok = false;
                            continue;
                            }
                        IROperand* v = (IROperand*)x.ops().get((u32)1);
                        IRInsn* fa = (IRInsn*)addrs.get((Hashable*)o.val());
                        IROperand* fi = (IROperand*)fa.ops().get((u32)1);
                        if (fi.kind() == (u8)OPK_IMMI && fi.imm() == (i64)0 && v.kind() == (u8)OPK_USE)
                            {
                            // The vtable: a block's class.
                            IRInsn* vd = (IRInsn*)defOf.get((Hashable*)v.val());
                            if (vd != 0 && vd.isOp(opAddrOf) && ((IROperand*)vd.ops().get((u32)0)).kind() == (u8)OPK_SYM)
                                cls = ((IROperand*)vd.ops().get((u32)0)).name();
                            }
                        else if (v.kind() == (u8)OPK_USE && v.val().ty() != (String*)0
                                 && IRType.isPtr(v.val().ty()) && v.val().ty().hasPrefix(String.withCString("Ptr(Agg(")))
                            ok = false;     // an object: its reference would not be given back
                        drop.set((Hashable*)x, (Object*)x);
                        }
                    }
                }
            if (!ok || cls == (String*)0 || !cls.hasPrefix(String.withCString("ParImpl$")))
                continue;
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                u32 i = (u32)0;
                while (i < bb.insns().count())
                    {
                    IRInsn* x = (IRInsn*)bb.insns().get(i);
                    if (drop.get((Hashable*)x) == (Object*)0)
                        {
                        i = i + (u32)1;
                        continue;
                        }
                    if (x.memRes() != 0)
                        self.rewriteUsesTo(fn, x.memRes(), (IROperand*)x.ops().get(x.ops().count() - (u32)1));
                    bb.insns().removeAt(i);
                    }
                }
            }
        }

    // Whether block class cls runs under :goal(speed) (its run's loop is
    // marked so); two blocks of different goals stay apart.
    final bool cpRunSpeed(IRModule* m, String* cls)
        {
        IRFunc* run = self.funcNamed(m, String.withFormat("%s$run", cls.cString()));
        return run != (IRFunc*)0 && run.speedHeaders() != (Array*)0 && run.speedHeaders().count() > (u32)0;
        }

    // Each block class's function as written: the one storing its vtable.
    final void cpRecordHomes(IRModule* m)
        {
        _cpHome = new Map();
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* x = (IRInsn*)bb.insns().get(i);
                    if (!x.isOp(opAddrOf) || ((IROperand*)x.ops().get((u32)0)).kind() != (u8)OPK_SYM)
                        continue;
                    String* nm = ((IROperand*)x.ops().get((u32)0)).name();
                    if (!nm.hasPrefix(String.withCString("ParImpl$")) || !nm.hasSuffix(String.withCString("$vtbl")))
                        continue;
                    String* cls = nm.substringBytes((u32)0, nm.byteLength() - (u32)5);
                    if (_cpHome.get((Hashable*)cls) == (Object*)0)
                        _cpHome.set((Hashable*)cls, (Object*)fn.name());
                    }
                }
            }
        // Any candidates at all: else nothing here changes the program (the
        // runtime's entry points are not kept, no pass sees a difference).
        _cpMay = false;
        Array* cs = _cpHome.allKeys();
        for (u32 i = (u32)0; i < cs.count() && !_cpMay; i = i + (u32)1)
            {
            String* a = (String*)cs.get(i);
            if (cpRunWrites(m, a) == (Map*)0)
                continue;
            for (u32 j = (u32)0; j < cs.count() && !_cpMay; j = j + (u32)1)
                {
                String* b = (String*)cs.get(j);
                if (i != j && !cpSameHome(a, b) && cpRunSpeed(m, a) == cpRunSpeed(m, b) && cpRunWrites(m, b) != (Map*)0)
                    _cpMay = true;
                }
            }
        }

    // Two blocks written in one function: the parser fused them, or chose
    // not to (different goals, a neighbour read …); that stands.
    final bool cpSameHome(String* a, String* b)
        {
        if (_cpHome == (Map*)0)
            return true;
        String* ha = (String*)_cpHome.get((Hashable*)a);
        String* hb = (String*)_cpHome.get((Hashable*)b);
        return ha == (String*)0 || hb == (String*)0 || ha.equals(hb);
        }

    // A call that runs a block: Par$run(obj, lo, hi).
    final bool cpIsRun(IRInsn* n)
        {
        if (!n.isOp(opCall) || n.ops().count() != (u32)5)
            return false;
        IROperand* c = (IROperand*)n.ops().get((u32)0);
        return c.kind() == (u8)OPK_SYM && c.name().equals(String.withCString("Par$run"))
               && ((IROperand*)n.ops().get((u32)1)).kind() == (u8)OPK_USE;
        }

    // A block a run became that may fuse: not one of a copy as written.
    final bool cpFusable(IRBlock* b)
        {
        if (!cpFromRun(b))
            return false;
        for (u32 k = (u32)0; k < _cpDeoutPrefixes.count(); k = k + (u32)1)
            {
            String* pfx = (String*)_cpDeoutPrefixes.get(k);
            if (b.name().hasPrefix(pfx) && _cpNoFuse != (Map*)0 && _cpNoFuse.get((Hashable*)pfx) != (Object*)0)
                return false;
            }
        return true;
        }

    // An address known before the pair: defined before it, or a field or
    // constant-index element address of such a value (not of a new object).
    final bool cpAddrBefore(IRValue* a, Map* inRegion, Map* fresh)
        {
        if (fresh.get((Hashable*)a) != (Object*)0)
            return false;
        IRInsn* d = (IRInsn*)inRegion.get((Hashable*)a);
        if (d == 0)
            return true;
        if (!(d.isOp(opFieldAddr) || d.isOp(opElementAddr)) || d.ops().count() != (u32)2)
            return false;
        IROperand* b = (IROperand*)d.ops().get((u32)0);
        IROperand* k = (IROperand*)d.ops().get((u32)1);
        return b.kind() == (u8)OPK_USE && inRegion.get((Hashable*)b.val()) == (Object*)0
               && fresh.get((Hashable*)b.val()) == (Object*)0 && k.kind() == (u8)OPK_IMMI;
        }

    // What block class cls's run writes, read from its loop while it is
    // still scalar: field f of the block (a captured pointer) -> [element
    // bytes, lowest offset + 65536, highest offset + 65536], each store at
    // f[i + c] with i the item. 0 when a store is of another shape, the
    // block writes itself, or it calls anything.
    final Map* cpRunWrites(IRModule* m, String* cls)
        {
        String* want = String.withFormat("%s$run", cls.cString());
        IRFunc* run = (IRFunc*)0;
        for (u32 f = (u32)0; f < m.funcs().count() && run == (IRFunc*)0; f = f + (u32)1)
            if (((IRFunc*)m.funcs().get(f)).name().equals(want))
                run = (IRFunc*)m.funcs().get(f);
        if (run == (IRFunc*)0 || run.params().count() < (u32)1)
            return (Map*)0;
        IRValue* self0 = (IRValue*)run.params().get((u32)0);
        Map* defOf = new Map();
        for (u32 b = (u32)0; b < run.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)run.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)bb.phis().get(i);
                if (x.res() != 0)
                    defOf.set((Hashable*)x.res(), (Object*)x);
                }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)bb.insns().get(i);
                if (x.res() != 0)
                    defOf.set((Hashable*)x.res(), (Object*)x);
                }
            }
        Map* out = new Map();
        for (u32 b = (u32)0; b < run.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)run.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* x = (IRInsn*)bb.insns().get(i);
                if (x.isOp(opCall) || x.opHas(OPF_CALL))
                    return (Map*)0;
                if (!x.opHas(OPF_WRITES))
                    continue;
                if (!x.isOp(opStore))
                    return (Map*)0;
                IROperand* ao = (IROperand*)x.ops().get((u32)0);
                IRInsn* ea = ao.kind() == (u8)OPK_USE ? (IRInsn*)defOf.get((Hashable*)ao.val()) : (IRInsn*)0;
                if (ea == 0 || !ea.isOp(opElementAddr) || ea.ops().count() != (u32)2)
                    return (Map*)0;
                // The base: a captured pointer, field f of the block.
                IROperand* bo = (IROperand*)ea.ops().get((u32)0);
                IRInsn* ld = bo.kind() == (u8)OPK_USE ? (IRInsn*)defOf.get((Hashable*)bo.val()) : (IRInsn*)0;
                i64 f = cpSelfField(ld, self0, defOf, true);
                if (f < (i64)0)
                    return (Map*)0;
                u32 es = cpFuseElemBytes(ea.res().ty());
                if (es == (u32)0)
                    return (Map*)0;
                // The index: the item, plus or minus a constant.
                i64 c = (i64)0;
                IROperand* io = (IROperand*)ea.ops().get((u32)1);
                if (!cpItemOffset(io, self0, defOf, &c) || c > (i64)60000 || c < (i64)-60000)
                    return (Map*)0;
                Number* key = Number.with((u32)f);
                Array* e = (Array*)out.get((Hashable*)key);
                u32 cc = (u32)(c + (i64)65536);
                if (e == (Array*)0)
                    {
                    e = Array.with((Object*)Number.with(es), (Object*)Number.with(cc));
                    e.add((Object*)Number.with(cc));
                    out.set((Hashable*)key, (Object*)e);
                    continue;
                    }
                if (((Number*)e.get((u32)0)).asU32() != es)
                    return (Map*)0;
                if (cc < ((Number*)e.get((u32)1)).asU32())
                    e.set((u32)1, (Object*)Number.with(cc));
                if (cc > ((Number*)e.get((u32)2)).asU32())
                    e.set((u32)2, (Object*)Number.with(cc));
                }
            }
        return out;
        }

    // Field f when ld is a load of field f of the block (self0), else -1.
    final i64 cpSelfField(IRInsn* ld, IRValue* self0, Map* defOf, bool needLoad)
        {
        if (ld == 0 || !ld.isOp(opLoad))
            return (i64)-1;
        IROperand* fo = (IROperand*)ld.ops().get((u32)0);
        IRInsn* fa = fo.kind() == (u8)OPK_USE ? (IRInsn*)defOf.get((Hashable*)fo.val()) : (IRInsn*)0;
        if (fa == 0 || !fa.isOp(opFieldAddr) || fa.ops().count() != (u32)2)
            return (i64)-1;
        IROperand* so = (IROperand*)fa.ops().get((u32)0);
        IROperand* ko = (IROperand*)fa.ops().get((u32)1);
        if (so.kind() != (u8)OPK_USE || so.val() != self0 || ko.kind() != (u8)OPK_IMMI)
            return (i64)-1;
        return ko.imm();
        }

    // An index that is the item (the loop's counter, from the chunk's lo,
    // field 1, stepping by one) plus a constant, through width changes.
    final bool cpItemOffset(IROperand* io, IRValue* self0, Map* defOf, i64* c)
        {
        IROperand* at = io;
        for (u32 guard = (u32)0; guard < (u32)8; guard = guard + (u32)1)
            {
            if (at.kind() != (u8)OPK_USE)
                return false;
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)at.val());
            if (d == 0)
                return false;
            if (d.isOp(opZExt) || d.isOp(opSExt) || d.isOp(opTrunc))
                {
                at = (IROperand*)d.ops().get((u32)0);
                continue;
                }
            if ((d.isOp(opAdd) || d.isOp(opSub)) && d.ops().count() == (u32)2)
                {
                i64 k = (i64)0;
                if (!constValue(defOf, (IROperand*)d.ops().get((u32)1), &k))
                    return false;
                *c = d.isOp(opAdd) ? *c + k : *c - k;
                at = (IROperand*)d.ops().get((u32)0);
                continue;
                }
            if (!d.isOp(opPhi) || d.ops().count() != (u32)4)
                return false;
            // The counter: from lo on entry, plus one round the loop.
            bool fromLo = false;
            bool step = false;
            for (u32 q = (u32)0; q + (u32)1 < d.ops().count(); q = q + (u32)2)
                {
                IROperand* v = (IROperand*)d.ops().get(q + (u32)1);
                IRInsn* vd = v.kind() == (u8)OPK_USE ? (IRInsn*)defOf.get((Hashable*)v.val()) : (IRInsn*)0;
                while (vd != 0 && (vd.isOp(opZExt) || vd.isOp(opSExt) || vd.isOp(opTrunc))
                       && ((IROperand*)vd.ops().get((u32)0)).kind() == (u8)OPK_USE)
                    vd = (IRInsn*)defOf.get((Hashable*)((IROperand*)vd.ops().get((u32)0)).val());
                i64 one = (i64)0;
                if (vd != 0 && cpSelfField(vd, self0, defOf, true) == (i64)1)
                    fromLo = true;
                else if (vd != 0 && vd.isOp(opAdd) && ((IROperand*)vd.ops().get((u32)0)).kind() == (u8)OPK_USE
                         && ((IROperand*)vd.ops().get((u32)0)).val() == d.res()
                         && constValue(defOf, (IROperand*)vd.ops().get((u32)1), &one) && one == (i64)1)
                    step = true;
                }
            return fromLo && step;
            }
        return false;
        }

    // A pair made adjacent with loads of older objects moved above A (#147
    // PR 5): before them, a check that no such load's address lies in what A
    // writes ([cap + (lo + min) * es, cap + (hi + max) * es) for each array
    // A stores to); apart, the moved order runs, and overlapping, a copy of
    // the pair as written (whose runs are never fused). Values the pair
    // makes for the code after it join in a block after both.
    final bool cpReorderChecked(IRFunc* fn, IRBlock* bb, u32 ia, u32 ib, Array* up, Array* down,
                                Array* checked, Map* aw, Map* inRegion)
        {
        IRInsn* ca = (IRInsn*)bb.insns().get(ia);
        IRInsn* cb = (IRInsn*)bb.insns().get(ib);
        Map* fieldsA = cpDeOutlineFields(fn, ((IROperand*)ca.ops().get((u32)1)).val());
        if (fieldsA == (Map*)0)
            return false;
        Array* keys = aw.allKeys();
        for (u32 k = (u32)0; k < keys.count(); k = k + (u32)1)
            {
            IROperand* cap = (IROperand*)fieldsA.get((Hashable*)keys.get(k));
            if (cap == (IROperand*)0 || cap.kind() != (u8)OPK_USE)
                return false;
            }
        String* i64t = String.withCString("I64");
        String* bt = String.withCString("Bool");
        Array* pre = new Array();
        for (u32 k = (u32)0; k < ia; k = k + (u32)1)
            pre.add(bb.insns().get(k));
        Array* region = new Array();
        for (u32 k = ia; k <= ib; k = k + (u32)1)
            region.add(bb.insns().get(k));
        Array* post = new Array();
        for (u32 k = ib + (u32)1; k < bb.insns().count(); k = k + (u32)1)
            post.add(bb.insns().get(k));
        IRInsn* oldTerm = bb.term();
        // The copy as written.
        Map* vmap = new Map();
        Map* bmap = new Map();
        for (u32 k = (u32)0; k < region.count(); k = k + (u32)1)
            self.dvName(vmap, (IRInsn*)region.get(k));
        Array* slow = new Array();
        for (u32 k = (u32)0; k < region.count(); k = k + (u32)1)
            {
            IRInsn* o = (IRInsn*)region.get(k);
            IRInsn* c = self.dvCloneInsn(o, vmap, bmap);
            if (o == ca || o == cb)
                _cpSlowRuns.set((Hashable*)c, (Object*)c);
            slow.add((Object*)c);
            }
        // The moved order, its memory rethreaded.
        IROperand* m0 = (IROperand*)ca.ops().get(ca.ops().count() - (u32)1);
        IRValue* lastB = cb.memRes();
        Array* order = new Array();
        order.addAll(up);
        order.add((Object*)ca);
        order.add((Object*)cb);
        order.addAll(down);
        IROperand* cur = m0;
        for (u32 k = (u32)0; k < order.count(); k = k + (u32)1)
            {
            IRInsn* n = (IRInsn*)order.get(k);
            if (n.memRes() != 0 && n.ops().count() > (u32)0)
                {
                IROperand* lm = (IROperand*)n.ops().get(n.ops().count() - (u32)1);
                if (lm.kind() == (u8)OPK_USE && lm.val() != 0 && lm.val().ty() != (String*)0
                    && IRType.is(lm.val().ty(), tyMem))
                    n.ops().set(n.ops().count() - (u32)1, (Object*)cur);
                cur = IROperand.useVal(n.memRes());
                }
            }
        // The check, at the end of what came before.
        bb.setInsns(pre);
        IROperand* lo = (IROperand*)ca.ops().get((u32)2);
        IROperand* hi = (IROperand*)ca.ops().get((u32)3);
        IRValue* ov = self.ppEmit(bb, String.withCString("Const"), bt, IROperand.immI((i64)0, bt), (IROperand*)0, (IROperand*)0);
        for (u32 q = (u32)0; q < checked.count(); q = q + (u32)1)
            {
            IRInsn* ld = (IRInsn*)checked.get(q);
            IRValue* x = ((IROperand*)ld.ops().get((u32)0)).val();
            IRInsn* xd = (IRInsn*)inRegion.get((Hashable*)x);
            if (xd != 0)
                {
                IRValue* nx = new IRValue(x.ty());
                IRInsn* fx = IRInsn.withOpOf(xd);
                fx.add((IROperand*)xd.ops().get((u32)0));
                fx.add((IROperand*)xd.ops().get((u32)1));
                fx.setRes(nx);
                bb.add(fx);
                x = nx;
                }
            u32 sz = IRType.isPtr(ld.res().ty()) ? (u32)8 : IRType.bytes(ld.res().ty());
            if (sz == (u32)0)
                sz = (u32)8;
            IRValue* xi = self.ppEmit(bb, String.withCString("PtrToInt"), i64t, IROperand.useVal(x), (IROperand*)0, (IROperand*)0);
            IRValue* xe = self.ppEmit(bb, String.withCString("Add"), i64t, IROperand.useVal(xi), IROperand.immI((i64)sz, i64t), (IROperand*)0);
            for (u32 k = (u32)0; k < keys.count(); k = k + (u32)1)
                {
                Array* e = (Array*)aw.get((Hashable*)keys.get(k));
                i64 es = (i64)((Number*)e.get((u32)0)).asU32();
                i64 cmin = (i64)((Number*)e.get((u32)1)).asU32() - (i64)65536;
                i64 cmax = (i64)((Number*)e.get((u32)2)).asU32() - (i64)65536;
                IROperand* cap = (IROperand*)fieldsA.get((Hashable*)keys.get(k));
                IRValue* ci = self.ppEmit(bb, String.withCString("PtrToInt"), i64t, cap, (IROperand*)0, (IROperand*)0);
                IRValue* l0 = self.ppEmit(bb, String.withCString("Add"), i64t, lo, IROperand.immI(cmin, i64t), (IROperand*)0);
                IRValue* l1 = self.ppEmit(bb, String.withCString("Mul"), i64t, IROperand.useVal(l0), IROperand.immI(es, i64t), (IROperand*)0);
                IRValue* ws = self.ppEmit(bb, String.withCString("Add"), i64t, IROperand.useVal(ci), IROperand.useVal(l1), (IROperand*)0);
                IRValue* h0 = self.ppEmit(bb, String.withCString("Add"), i64t, hi, IROperand.immI(cmax, i64t), (IROperand*)0);
                IRValue* h1 = self.ppEmit(bb, String.withCString("Mul"), i64t, IROperand.useVal(h0), IROperand.immI(es, i64t), (IROperand*)0);
                IRValue* we = self.ppEmit(bb, String.withCString("Add"), i64t, IROperand.useVal(ci), IROperand.useVal(h1), (IROperand*)0);
                IRValue* a1 = self.ppCmp(bb, String.withCString("ULT"), xi, we);
                IRValue* a2 = self.ppCmp(bb, String.withCString("ULT"), ws, xe);
                IRValue* both = self.ppEmit(bb, String.withCString("And"), bt, IROperand.useVal(a1), IROperand.useVal(a2), (IROperand*)0);
                ov = self.ppEmit(bb, String.withCString("Or"), bt, IROperand.useVal(ov), IROperand.useVal(both), (IROperand*)0);
                }
            }
        u32 tag = fn.blocks().count();
        IRBlock* fastB = new IRBlock(String.withFormat("%s_cpr%lu", bb.name().cString(), tag));
        IRBlock* slowB = new IRBlock(String.withFormat("%s_cpw%lu", bb.name().cString(), tag));
        IRBlock* join = new IRBlock(String.withFormat("%s_cpj%lu", bb.name().cString(), tag));
        for (u32 k = (u32)0; k < order.count(); k = k + (u32)1)
            fastB.add((IRInsn*)order.get(k));
        for (u32 k = (u32)0; k < slow.count(); k = k + (u32)1)
            slowB.add((IRInsn*)slow.get(k));
        IRInsn* tf = IRInsn.with(String.withCString("Branch"));
        tf.add(IROperand.block(join));
        fastB.setTerm(tf);
        IRInsn* ts = IRInsn.with(String.withCString("Branch"));
        ts.add(IROperand.block(join));
        slowB.setTerm(ts);
        IRInsn* cbr = IRInsn.with(String.withCString("CondBranch"));
        cbr.add(IROperand.useVal(ov));
        cbr.add(IROperand.block(slowB));
        cbr.add(IROperand.block(fastB));
        cbr.copyDbg(ca);
        bb.setTerm(cbr);
        for (u32 k = (u32)0; k < post.count(); k = k + (u32)1)
            join.add((IRInsn*)post.get(k));
        join.setTerm(oldTerm);
        // The blocks after bb now come from join.
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < ob.phis().count(); i = i + (u32)1)
                {
                IRInsn* ph = (IRInsn*)ob.phis().get(i);
                for (u32 q = (u32)0; q + (u32)1 < ph.ops().count(); q = q + (u32)2)
                    if (((IROperand*)ph.ops().get(q)).blk() == bb)
                        ph.ops().set(q, (Object*)IROperand.block(join));
                }
            }
        // Each value the pair makes, read after it: a phi in join.
        Array* after = new Array();
        after.addAll(post);
        if (oldTerm != 0)
            after.add((Object*)oldTerm);
        for (u32 k = (u32)0; k < region.count(); k = k + (u32)1)
            {
            IRValue* v = ((IRInsn*)region.get(k)).res();
            if (v == 0)
                continue;
            IRValue* pv = new IRValue(v.ty());
            IROperand* to = IROperand.useVal(pv);
            bool used = false;
            for (u32 i = (u32)0; i < after.count(); i = i + (u32)1)
                if (cpUses((IRInsn*)after.get(i), v))
                    {
                    used = true;
                    self.replaceUse((IRInsn*)after.get(i), v, to);
                    }
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* ob = (IRBlock*)fn.blocks().get(b);
                if (ob == bb)
                    continue;
                for (u32 i = (u32)0; i < ob.phis().count(); i = i + (u32)1)
                    if (cpUses((IRInsn*)ob.phis().get(i), v)) { used = true; self.replaceUse((IRInsn*)ob.phis().get(i), v, to); }
                for (u32 i = (u32)0; i < ob.insns().count(); i = i + (u32)1)
                    if (cpUses((IRInsn*)ob.insns().get(i), v)) { used = true; self.replaceUse((IRInsn*)ob.insns().get(i), v, to); }
                if (ob.term() != 0 && cpUses(ob.term(), v)) { used = true; self.replaceUse(ob.term(), v, to); }
                }
            if (!used)
                continue;
            IRInsn* ph = IRInsn.with(String.withCString("Phi"));
            ph.add(IROperand.block(fastB));
            ph.add(IROperand.useVal(v));
            ph.add(IROperand.block(slowB));
            ph.add(IROperand.useVal((IRValue*)vmap.get((Hashable*)v)));
            ph.setRes(pv);
            join.phis().add(ph);
            }
        // What read B's memory reads the moved order's last token.
        if (lastB != 0 && cur.val() != lastB)
            {
            for (u32 i = (u32)0; i < after.count(); i = i + (u32)1)
                self.replaceUse((IRInsn*)after.get(i), lastB, cur);
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* ob = (IRBlock*)fn.blocks().get(b);
                if (ob == bb)
                    continue;
                for (u32 i = (u32)0; i < ob.phis().count(); i = i + (u32)1)
                    self.replaceUse((IRInsn*)ob.phis().get(i), lastB, cur);
                for (u32 i = (u32)0; i < ob.insns().count(); i = i + (u32)1)
                    self.replaceUse((IRInsn*)ob.insns().get(i), lastB, cur);
                if (ob.term() != 0)
                    self.replaceUse(ob.term(), lastB, cur);
                }
            }
        u32 at = (u32)0;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            if (fn.blocks().get(b) == (Object*)bb)
                at = b + (u32)1;
        fn.blocks().insert(at, (Object*)join);
        fn.blocks().insert(at, (Object*)slowB);
        fn.blocks().insert(at, (Object*)fastB);
        for (u32 k = (u32)0; k < fn.blocks().count(); k = k + (u32)1)
            ((IRBlock*)fn.blocks().get(k)).setBix(k);
        // On the moved path, a moved load of a field stored before reads
        // the value stored (the check stands for what A could change).
        cpForwardLoads(fn, bb, fastB, checked);
        return true;
        }

    // Whether n reads v.
    final bool cpUses(IRInsn* n, IRValue* v)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() == v)
                return true;
            }
        return false;
        }

    // A block one of this function's runs became (its name has the prefix).
    final bool cpFromRun(IRBlock* b)
        {
        if (b.name() == (String*)0)
            return false;
        for (u32 k = (u32)0; k < _cpDeoutPrefixes.count(); k = k + (u32)1)
            if (b.name().hasPrefix((String*)_cpDeoutPrefixes.get(k)))
                return true;
        return false;
        }

    // The block class whose vtable is stored into obj before insn i of bb.
    final String* cpDeOutlineClass(IRBlock* bb, u32 i, IRValue* obj)
        {
        Map* defOf = new Map();
        for (u32 k = (u32)0; k < i; k = k + (u32)1)
            {
            IRInsn* x = (IRInsn*)bb.insns().get(k);
            if (x.res() != 0)
                defOf.set((Hashable*)x.res(), (Object*)x);
            }
        for (u32 k = i; k > (u32)0; k = k - (u32)1)
            {
            IRInsn* st = (IRInsn*)bb.insns().get(k - (u32)1);
            if (!st.isOp(opStore) || st.ops().count() < (u32)2)
                continue;
            IROperand* a = (IROperand*)st.ops().get((u32)0);
            IROperand* v = (IROperand*)st.ops().get((u32)1);
            if (a.kind() != (u8)OPK_USE || v.kind() != (u8)OPK_USE)
                continue;
            IRInsn* fa = (IRInsn*)defOf.get((Hashable*)a.val());
            IRInsn* vt = (IRInsn*)defOf.get((Hashable*)v.val());
            if (fa == 0 || vt == 0 || !fa.isOp(opFieldAddr) || !vt.isOp(opAddrOf) || fa.ops().count() != (u32)2)
                continue;
            IROperand* fo = (IROperand*)fa.ops().get((u32)0);
            IROperand* fi = (IROperand*)fa.ops().get((u32)1);
            IROperand* vs = (IROperand*)vt.ops().get((u32)0);
            if (fo.kind() != (u8)OPK_USE || fo.val() != obj || fi.kind() != (u8)OPK_IMMI || fi.imm() != (i64)0 || vs.kind() != (u8)OPK_SYM)
                continue;
            String* sym = vs.name();
            if (!sym.hasPrefix(String.withCString("ParImpl$")) || !sym.hasSuffix(String.withCString("$vtbl")))
                return (String*)0;
            return sym.substringBytes((u32)0, sym.byteLength() - (u32)5);
            }
        return (String*)0;
        }

    final void parProposeOutline(IRModule* m)
        {
        // The functions made here are visited too (the count grows): a loop
        // outlined serially is in one, and so are the loops inside it. A par
        // block's functions are left alone; a kernel made here is marked.
        Array* stems = self.parKernelStems(m);
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            if (fn.blocks().count() == (u32)0 || self.parBlockFn(fn, stems))
                continue;
            bool again = true;
            u32 guard = (u32)0;
            // Loops that are not blocks, by header: a loop inside one of them
            // is judged on its own (the work inside a timing loop), as the
            // parser's scan judges it.
            Array* declined = new Array();
            // A serially outlined loop's function: that loop was judged
            // already; the loops inside it were not.
            if (fn.name().hasPrefix(String.withCString("ParOut$")))
                {
                Array* ls = self.lrcLoops(fn);
                for (u32 i = (u32)0; i < ls.count(); i = i + (u32)1)
                    {
                    LRCLoop* L = (LRCLoop*)ls.get(i);
                    bool inner = false;
                    for (u32 j = (u32)0; j < ls.count() && !inner; j = j + (u32)1)
                        {
                        LRCLoop* M = (LRCLoop*)ls.get(j);
                        if (M != L && M.header() != L.header() && self.hasBlock(M.body(), L.header()))
                            inner = true;
                        }
                    if (!inner)
                        declined.add((Object*)L.header());
                    }
                }
            while (again && guard < (u32)64)
                {
                again = false;
                guard = guard + (u32)1;
                _ppModule = m;
                Array* loops = self.lrcLoops(fn);
                // Outermost first: a loop is taken only once every loop
                // around it has been declined.
                bool progress = true;
                while (progress && !again)
                    {
                    progress = false;
                for (u32 i = (u32)0; i < loops.count() && !again; i = i + (u32)1)
                    {
                    LRCLoop* L = (LRCLoop*)loops.get(i);
                    if (declined.indexOf((Object*)L.header()) != (u32)$FFFFFFFF)
                        continue;
                    bool inner = false;
                    for (u32 j = (u32)0; j < loops.count() && !inner; j = j + (u32)1)
                        {
                        LRCLoop* M = (LRCLoop*)loops.get(j);
                        if (M != L && M.header() != L.header() && self.hasBlock(M.body(), L.header())
                            && declined.indexOf((Object*)M.header()) == (u32)$FFFFFFFF)
                            inner = true;
                        }
                    if (inner)
                        continue;
                    progress = true;
                    declined.add((Object*)L.header());
                    // The program's loops only: one with no source line, or the
                        // standard library's (the runtime's own loops among them:
                        // outlining Data.withLength's made a block that made a
                        // block), stays.
                    // A loop the program marked `: serial` runs as written (#727).
                    if (ppSerialLoop(fn, L))
                        continue;
                    IRInsn* at = ppFirstDbg(L);
                    if (at == (IRInsn*)0)
                        continue;
                    String* path = (String*)IRDbg.files().get(at.dbgFile());
                    if (path == (String*)0 || IRDbg.isLibraryPath(path))
                        continue;
                    _ppWarnAt = String.withFormat("%s:%ld:%ld", path.cString(), (i32)at.dbgLine(), (i32)at.dbgCol());
                    String* verdict = ppVerdict(fn, L);
                    if (verdict != (String*)0)
                        {
                        _ppWhere = optSourceName(fn.name());
                        ppNo(verdict.cString());
                        self.ppWarnAuto(verdict);
                        continue;
                        }
                    if (ppOutlineLoop(m, fn, L, at))
                        again = true;
                    }
                    }
                }
            if (again && guard == (u32)64)
                optRoundCap("the par outliner", (u32)64, fn);
            }
        }

    // The memory token current at the end of block b: the last one an
    // instruction of b produces, else the one current at the end of b's only
    // predecessor, up to the entry and the function's own token. 0 where a
    // join (two predecessors) comes first: there is no one token there.
    final IRValue* ppMemAtEnd(IRFunc* fn, IRBlock* b)
        {
        IRBlock* at = b;
        for (u32 guard = (u32)0; at != (IRBlock*)0 && guard < (u32)256; guard = guard + (u32)1)
            {
            for (u32 i = at.insns().count(); i > (u32)0; i = i - (u32)1)
                {
                IRInsn* n = (IRInsn*)at.insns().get(i - (u32)1);
                if (n.memRes() != (IRValue*)0)
                    return n.memRes();
                }
            IRBlock* pred = (IRBlock*)0;
            u32 preds = (u32)0;
            for (u32 k = (u32)0; k < fn.blocks().count(); k = k + (u32)1)
                {
                IRBlock* q = (IRBlock*)fn.blocks().get(k);
                IRInsn* t = q.term();
                if (t == (IRInsn*)0)
                    continue;
                for (u32 o = (u32)0; o < t.ops().count(); o = o + (u32)1)
                    {
                    IROperand* op = (IROperand*)t.ops().get(o);
                    if (op.kind() == (u8)OPK_BLOCK && op.blk() == at)
                        {
                        if (pred != q)
                            preds = preds + (u32)1;
                        pred = q;
                        }
                    }
                }
            if (preds == (u32)0)
                {
                // The entry: the function's own token, its last parameter.
                if (at == (IRBlock*)fn.blocks().get((u32)0) && fn.params().count() > (u32)0)
                    {
                    IRValue* m = (IRValue*)fn.params().get(fn.params().count() - (u32)1);
                    return ppIsMem(m) ? m : (IRValue*)0;
                    }
                return (IRValue*)0;
                }
            if (preds > (u32)1)
                return (IRValue*)0;
            at = pred;
            }
        return (IRValue*)0;
        }

    static void ppAddOnce(Array* a, IRValue* v)
        {
        if (a.indexOf((Object*)v) == (u32)$FFFFFFFF)
            a.add((Object*)v);
        }

    // The instructions of a block, phis and terminator included, in order.
    static Array* ppAllInsns(IRBlock* b)
        {
        Array* out = new Array();
        out.addAll(b.phis());
        out.addAll(b.insns());
        if (b.term() != (IRInsn*)0)
            out.add((Object*)b.term());
        return out;
        }

    // L holds an exception's way out of a call (an Invoke, whose unwind edge
    // a block of its own would not have), a landing pad or a Resume: a C++
    // function read with its handlers, where the loop stays as it is. A call
    // that may throw with no handler in the loop is a Call, judged as any.
    static bool ppHandlerIn(LRCLoop* L)
        {
        for (u32 b = (u32)0; b < L.body().count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)L.body().get(b);
            if (blk.term() != (IRInsn*)0 && (blk.term().isInvoke() || blk.term().isOp(opResume)))
                return true;
            for (u32 k = (u32)0; k < blk.insns().count(); k = k + (u32)1)
                if (((IRInsn*)blk.insns().get(k)).isOp(opLandingPad))
                    return true;
            }
        return false;
        }

    // L's header is one a `: serial` marked, or a copy of one (`<header>_…`)
    // (#727).
    final bool ppSerialLoop(IRFunc* fn, LRCLoop* L)
        {
        String* name = L.header().name();
        if (name == (String*)0)
            return false;
        Array* hs = fn.serialHeaders();
        for (u32 k = (u32)0; k < hs.count(); k = k + (u32)1)
            {
            String* h = (String*)hs.get(k);
            if (name.hasPrefix(h) && (name.byteLength() == h.byteLength() || name.byteAt(h.byteLength()) == (u8)'_'))
                return true;
            }
        return false;
        }

    final bool ppOutlineLoop(IRModule* m, IRFunc* fn, LRCLoop* L, IRInsn* at)
        {
        _ppWhere = optSourceName(fn.name());
        if (at != (IRInsn*)0)
            _ppWhere = String.withFormat("%s:%ld", optSourceName(fn.name()).cString(), (i32)at.dbgLine());
        IRBlock* P = L.pre();
        IRBlock* H = L.header();
        Array* body = L.body();
        if (P == (IRBlock*)0 || P.term() == (IRInsn*)0 || !P.term().isOp(opBranch))
            return ppNo("cut 1");
        if (ppHandlerIn(L))
            return ppNo("an exception may be caught inside it");
        Map* defBlk = self.defBlockMap(fn);
        // One exit block.
        IRBlock* E = (IRBlock*)0;
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            IRInsn* t = ((IRBlock*)body.get(b)).term();
            if (t == (IRInsn*)0)
                return ppNo("cut 2");
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() != (u8)OPK_BLOCK || self.hasBlock(body, o.blk()))
                    continue;
                if (E == (IRBlock*)0)
                    E = o.blk();
                else if (E != o.blk())
                    return ppNo("cut 3");
                }
            if (t.isOp(opReturn))
                return ppNo("cut 4");
            }
        if (E == (IRBlock*)0)
            return ppNo("cut 5");
        // A frame slot's address taken in the loop (a local array's) is the
        // same every iteration: taken before the loop instead, it is an
        // ordinary value the block captures.
        bool hoisted = false;
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)body.get(b);
            u32 i = (u32)0;
            while (i < bb.insns().count())
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.isOp(opAddrOf) && n.ops().count() == 1
                    && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_USE
                    && ppIsPinned(fn, ((IROperand*)n.ops().get((u32)0)).val()))
                    {
                    bb.insns().removeAt(i);
                    P.insns().add((Object*)n);
                    hoisted = true;
                    continue;
                    }
                i = i + (u32)1;
                }
            }
        if (hoisted)
            defBlk = self.defBlockMap(fn);
        // The values the loop reads from outside it.
        Array* liveIns = new Array();
        Array* memIns = new Array();
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            Array* all = ppAllInsns((IRBlock*)body.get(b));
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(i);
                // An address nothing uses (a promoted local's, which dead-code
                // removes later) reads nothing.
                if (n.isOp(opAddrOf) && n.res() != (IRValue*)0
                    && self.aeUsersOf(fn, n.res()).count() == (u32)0)
                    continue;
                for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)n.ops().get(k);
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                        continue;
                    IRBlock* db = (IRBlock*)defBlk.get((Hashable*)o.val());
                    if (db != (IRBlock*)0 && self.hasBlock(body, db))
                        continue;
                    if (ppIsMem(o.val()))
                        ppAddOnce(memIns, o.val());
                    else
                        ppAddOnce(liveIns, o.val());
                    }
                }
            }
        // A loop that touches no memory (a pure reduction) still needs a
        // token for the call: the one current where the loop begins.
        if (memIns.count() == (u32)0)
            {
            IRValue* cur = ppMemAtEnd(fn, P);
            if (cur != (IRValue*)0)
                memIns.add((Object*)cur);
            }
        if (memIns.count() != (u32)1)
            return ppNo(String.withFormat("cut 6: %u memory tokens in", memIns.count()).cString());
        // A frame slot is the function's own: not passed.
        for (u32 i = (u32)0; i < fn.pinned().count(); i = i + (u32)1)
            if (liveIns.indexOf((Object*)((IRPinned*)fn.pinned().get(i)).val()) != (u32)$FFFFFFFF)
                return ppNo("cut 7");
        // What is live after it: one memory token at most, and one value.
        Array* memOuts = new Array();
        Array* liveOuts = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)fn.blocks().get(b);
            if (hasBlock(body, ob))
                continue;
            Array* all = ppAllInsns(ob);
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(i);
                u32 fromBody = (u32)0;
                for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)n.ops().get(k);
                    if (o.kind() == (u8)OPK_BLOCK && self.hasBlock(body, o.blk()))
                        fromBody = fromBody + (u32)1;
                    if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                        continue;
                    IRBlock* db = (IRBlock*)defBlk.get((Hashable*)o.val());
                    if (db == (IRBlock*)0 || !self.hasBlock(body, db))
                        continue;
                    if (ppIsMem(o.val()))
                        ppAddOnce(memOuts, o.val());
                    else
                        ppAddOnce(liveOuts, o.val());
                    }
                // A phi in the exit with two edges from the loop: they become
                // one edge from the call.
                if (n.isOp(opPhi) && fromBody > 1)
                    return ppNo("cut 8");
                }
            }
        if (memOuts.count() > (u32)1)
            return ppNo("cut 9");
        // Stage 3: a block of its own, run by the par runtime, where the shape
        // is one it can split (ppOutlinePar says which).
        _ppWhere = optSourceName(fn.name());
        if (at != (IRInsn*)0)
            _ppWhere = String.withFormat("%s:%ld", optSourceName(fn.name()).cString(), (i32)at.dbgLine());
        if (ppOutlinePar(m, fn, L, at, E, liveIns, (IRValue*)memIns.get((u32)0),
                         memOuts.count() == (u32)1 ? (IRValue*)memOuts.get((u32)0) : (IRValue*)0, liveOuts))
            {
            ppTrace("a block");
            self.ppWarnAuto((String*)0);
            return true;
            }
        // Too small to be a block, and no loop inside it to judge: it stays,
        // not outlined serially.
        if (_ppStayPut)
            {
            _ppStayPut = false;
            return false;
            }
        self.ppWarnAuto(_ppLastWhy != (String*)0 ? _ppLastWhy : String.withCString("its items could not be shown independent"));
        if (liveOuts.count() > (u32)1)
            return ppNo("cut 10");
        IRValue* outV = liveOuts.count() == (u32)1 ? (IRValue*)liveOuts.get((u32)0) : (IRValue*)0;

        // The outlined function.
        _ppOutN = _ppOutN + (u32)1;
        String* name = String.withFormat("ParOut$%u%s$run", _ppOutN, optModTag().cString());
        IRFunc* O = new IRFunc();
        O.setName(name);
        O.setRet(outV != (IRValue*)0 ? outV.ty() : String.withCString("Void"));
        if (fn.hasDbg())
            O.setDbg(fn.dbgFile(), fn.dbgLine(), fn.dbgCol());
        Map* remap = new Map();
        String* sig = String.withCString("(");
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)liveIns.get(i);
            IRValue* p = new IRValue(v.ty());
            O.addParam(p);
            remap.set((Hashable*)v, (Object*)IROperand.useVal(p));
            if (i > (u32)0)
                sig.appendCString(", ");
            sig.append(v.ty());
            }
        sig.appendCString(") -> ");
        sig.append(O.ret());
        IRValue* mp = new IRValue(String.withCString("Mem"));
        O.addParam(mp);
        remap.set((Hashable*)memIns.get((u32)0), (Object*)IROperand.useVal(mp));
        Map* blockMap = new Map();
        IRBlock* entry = new IRBlock(String.withCString("bb_entry"));
        IRBlock* exitB = new IRBlock(String.withCString("bb_out_exit"));
        blockMap.set((Hashable*)E, (Object*)exitB);
        Array* ordered = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)fn.blocks().get(b);
            if (!self.hasBlock(body, ob))
                continue;
            ordered.add((Object*)ob);
            blockMap.set((Hashable*)ob, (Object*)new IRBlock(ob.name()));
            Array* all = ppAllInsns(ob);
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(i);
                if (n.res() != (IRValue*)0)
                    remap.set((Hashable*)n.res(), (Object*)IROperand.useVal(new IRValue(n.res().ty())));
                if (n.memRes() != (IRValue*)0)
                    remap.set((Hashable*)n.memRes(), (Object*)IROperand.useVal(new IRValue(n.memRes().ty())));
                }
            }
        IRInsn* br = IRInsn.with(String.withCString("Branch"));
        br.add(IROperand.block((IRBlock*)blockMap.get((Hashable*)H)));
        entry.setTerm(br);
        O.addBlock(entry);
        for (u32 b = (u32)0; b < ordered.count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)ordered.get(b);
            IRBlock* nb = (IRBlock*)blockMap.get((Hashable*)ob);
            for (u32 i = (u32)0; i < ob.phis().count(); i = i + (u32)1)
                {
                IRInsn* c = self.cloneInsn(remap, blockMap, (IRInsn*)ob.phis().get(i));
                // The edge from the preheader is the edge from the entry now.
                for (u32 k = (u32)0; k < c.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)c.ops().get(k);
                    if (o.kind() == (u8)OPK_BLOCK && o.blk() == P)
                        c.ops().set(k, (Object*)IROperand.block(entry));
                    }
                nb.addPhi(c);
                }
            for (u32 i = (u32)0; i < ob.insns().count(); i = i + (u32)1)
                nb.add(self.cloneInsn(remap, blockMap, (IRInsn*)ob.insns().get(i)));
            nb.setTerm(self.cloneInsn(remap, blockMap, ob.term()));
            O.addBlock(nb);
            }
        IRInsn* ret = IRInsn.with(String.withCString("Return"));
        if (outV != (IRValue*)0)
            ret.add(IROperand.useVal(self.remappedValue(remap, outV)));
        ret.add(IROperand.useVal(memOuts.count() == (u32)1 ? self.remappedValue(remap, (IRValue*)memOuts.get((u32)0)) : mp));
        exitB.setTerm(ret);
        O.addBlock(exitB);
        m.addFunc(O);
        m.addSym(IRSymbol.func(name, sig, false, false));

        // In its place, the call.
        IRInsn* call = IRInsn.with(String.withCString("Call"));
        call.setCc(String.withCString("CallConv::Standard"));
        if (at != (IRInsn*)0)
            call.copyDbg(at);
        call.add(IROperand.sym(name));
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            call.add(IROperand.useVal((IRValue*)liveIns.get(i)));
        call.add(IROperand.useVal((IRValue*)memIns.get((u32)0)));
        IRValue* memOut = new IRValue(String.withCString("Mem"));
        call.setMemRes(memOut);
        IRValue* callRes = (IRValue*)0;
        if (outV != (IRValue*)0)
            {
            callRes = new IRValue(outV.ty());
            call.setRes(callRes);
            }
        P.add(call);
        IRInsn* jump = IRInsn.with(String.withCString("Branch"));
        jump.copyDbg(P.term());
        jump.add(IROperand.block(E));
        P.setTerm(jump);
        for (u32 i = (u32)0; i < E.phis().count(); i = i + (u32)1)
            {
            IRInsn* phi = (IRInsn*)E.phis().get(i);
            for (u32 k = (u32)0; k < phi.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)phi.ops().get(k);
                if (o.kind() == (u8)OPK_BLOCK && self.hasBlock(body, o.blk()))
                    phi.ops().set(k, (Object*)IROperand.block(P));
                }
            }
        if (memOuts.count() == (u32)1)
            self.rewriteUsesTo(fn, (IRValue*)memOuts.get((u32)0), IROperand.useVal(memOut));
        if (outV != (IRValue*)0)
            self.rewriteUsesTo(fn, outV, IROperand.useVal(callRes));
        Array* keep = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            if (!self.hasBlock(body, (IRBlock*)fn.blocks().get(b)))
                keep.add(fn.blocks().get(b));
        fn.setBlocks(keep);
        ppTrace("serial");
        return true;
        }

    // A function defined here that touches no memory at all (no load, store,
    // call but to such a function, or reference counting): what it returns
    // is its arguments' alone.
    final bool ppPureFn(String* name, u32 depth)
        {
        if (depth > (u32)4 || _ppModule == (IRModule*)0)
            return false;
        IRFunc* f = self.funcNamed(_ppModule, name);
        if (f == (IRFunc*)0 || f.blocks().count() == (u32)0)
            return false;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                u16 oc = n.opc();
                if (oc == opCall)
                    {
                    IROperand* c = n.ops().count() > (u32)0 ? (IROperand*)n.ops().get((u32)0) : (IROperand*)0;
                    if (c == (IROperand*)0 || c.kind() != (u8)OPK_SYM || !ppPureFn(c.name(), depth + (u32)1))
                        return false;
                    continue;
                    }
                // An address nothing uses (a promoted local's, which dead-code
                // removes later) touches nothing.
                if (oc == opAddrOf && n.res() != (IRValue*)0
                    && self.aeUsersOf(f, n.res()).count() == (u32)0)
                    continue;
                if (self.mayWriteMemory(oc) || (oc == opLoad || oc == opLoadVolatile) || oc == opAddrOf)
                    return false;
                }
            }
        return true;
        }

    // The index terms (operands, summed) are iteration iv's own: one is
    // iv * c (iv itself, c = 1, an extension of either), and the others sum
    // to a value in [0, c), so that no two iterations' elements meet.
    final bool ppRowOwned(Array* terms, IRValue* iv, Map* defOf)
        {
        Array* flat = new Array();
        for (u32 i = (u32)0; i < terms.count(); i = i + (u32)1)
            ppFlattenAdd((IROperand*)terms.get(i), defOf, flat, (u32)0);
        i64 c = (i64)0;
        i64 lo = (i64)0;
        i64 hi = (i64)0;
        for (u32 i = (u32)0; i < flat.count(); i = i + (u32)1)
            {
            IROperand* t = (IROperand*)flat.get(i);
            i64 k = (i64)0;
            if (constValue(defOf, t, &k))
                {
                lo = lo + k;
                hi = hi + k;
                continue;
                }
            IRValue* v = ppStripExt(t.val(), defOf);
            if (v == iv)
                {
                if (c != (i64)0)
                    return false;
                c = (i64)1;
                continue;
                }
            IRInsn* m = (IRInsn*)defOf.get((Hashable*)v);
            if (m != (IRInsn*)0 && m.isOp(opMul) && m.ops().count() == 2)
                {
                IROperand* a = (IROperand*)m.ops().get((u32)0);
                IROperand* b = (IROperand*)m.ops().get((u32)1);
                i64 s = (i64)0;
                IROperand* other = (IROperand*)0;
                if (constValue(defOf, b, &s))
                    other = a;
                else if (constValue(defOf, a, &s))
                    other = b;
                if (other != (IROperand*)0 && s > (i64)0 && other.kind() == (u8)OPK_USE)
                    {
                    if (ppStripExt(other.val(), defOf) == iv)
                        {
                        if (c != (i64)0)
                            return false;
                        c = s;
                        continue;
                        }
                    i64 l2 = (i64)0;
                    i64 h2 = (i64)0;
                    if (!ppIval(other.val(), defOf, (u32)0, &l2, &h2))
                        return false;
                    lo = lo + l2 * s;
                    hi = hi + h2 * s;
                    continue;
                    }
                }
            i64 l3 = (i64)0;
            i64 h3 = (i64)0;
            if (!ppIval(t.val(), defOf, (u32)0, &l3, &h3))
                return false;
            lo = lo + l3;
            hi = hi + h3;
            }
        if (c == (i64)0)
            return false;
        _ppRowC = c;
        _ppRowLo = lo;
        _ppRowHi = hi;
        return lo >= (i64)0 && hi < c;
        }

    final void ppFlattenAdd(IROperand* o, Map* defOf, Array* out, u32 depth)
        {
        if (o.kind() == (u8)OPK_USE && depth < (u32)6)
            {
            IRValue* v = o.val();
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
            // Through a sign extension of a sum: C's int index arithmetic,
            // which may not overflow.
            if (d != (IRInsn*)0 && d.isOp(opSExt) && d.ops().count() == 1)
                {
                IRInsn* inner = (IRInsn*)defOf.get((Hashable*)((IROperand*)d.ops().get((u32)0)).val());
                if (inner != (IRInsn*)0 && inner.isOp(opAdd))
                    d = inner;
                }
            if (d != (IRInsn*)0 && d.isOp(opAdd) && d.ops().count() == 2)
                {
                ppFlattenAdd((IROperand*)d.ops().get((u32)0), defOf, out, depth + (u32)1);
                ppFlattenAdd((IROperand*)d.ops().get((u32)1), defOf, out, depth + (u32)1);
                return;
                }
            }
        out.add((Object*)o);
        }

    final IRValue* ppStripExt(IRValue* v, Map* defOf)
        {
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        while (d != (IRInsn*)0 && (d.isOp(opSExt) || d.isOp(opZExt))
               && d.ops().count() == (u32)1 && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            {
            v = ((IROperand*)d.ops().get((u32)0)).val();
            d = (IRInsn*)defOf.get((Hashable*)v);
            }
        return v;
        }

    // The values v takes where it is used, when known: a constant; an
    // extension, or a sum or difference with a constant, of a value known;
    // a counting loop's induction phi (from a constant, by a positive
    // constant step, while it is below a constant: [start, bound - 1]).
    final bool ppIval(IRValue* v, Map* defOf, u32 depth, i64* lo, i64* hi)
        {
        if (depth > (u32)6 || v == (IRValue*)0)
            return false;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == (IRInsn*)0)
            return false;
        u16 oc = d.opc();
        if (oc == opConst)
            {
            IROperand* k = (IROperand*)d.ops().get((u32)0);
            if (k.kind() != (u8)OPK_IMMI)
                return false;
            lo[0] = k.imm();
            hi[0] = k.imm();
            return true;
            }
        if ((oc == opSExt || oc == opZExt) && d.ops().count() == 1
            && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            {
            if (!ppIval(((IROperand*)d.ops().get((u32)0)).val(), defOf, depth + (u32)1, lo, hi))
                return false;
            return oc == opSExt || lo[0] >= 0;
            }
        if ((oc == opAdd || oc == opSub) && d.ops().count() == 2)
            {
            i64 k = (i64)0;
            IROperand* a = (IROperand*)d.ops().get((u32)0);
            IROperand* b = (IROperand*)d.ops().get((u32)1);
            bool sub = oc == opSub;
            IROperand* x = (IROperand*)0;
            if (constValue(defOf, b, &k))
                x = a;
            else if (!sub && self.constValue(defOf, a, &k))
                x = b;
            if (x == (IROperand*)0 || x.kind() != (u8)OPK_USE)
                return false;
            if (!ppIval(x.val(), defOf, depth + (u32)1, lo, hi))
                return false;
            if (sub)
                k = (i64)0 - k;
            lo[0] = lo[0] + k;
            hi[0] = hi[0] + k;
            return true;
            }
        if (oc == opPhi && d.ops().count() == 4 && _ppDefBlk != (Map*)0)
            return ppIvalPhi(d, defOf, lo, hi);
        return false;
        }

    final bool ppIvalPhi(IRInsn* phi, Map* defOf, i64* lo, i64* hi)
        {
        IRValue* pv = phi.res();
        IRBlock* H = (IRBlock*)_ppDefBlk.get((Hashable*)pv);
        if (H == (IRBlock*)0 || H.term() == (IRInsn*)0 || !H.term().isOp(opCondBranch)
            || H.term().ops().count() < (u32)3)
            return false;
        // The start (a constant) and the step (pv + a positive constant).
        i64 start = (i64)0;
        i64 step = (i64)0;
        bool haveStart = false;
        IRBlock* latch = (IRBlock*)0;
        for (u32 e = (u32)0; e < (u32)2; e = e + (u32)1)
            {
            IROperand* eb = (IROperand*)phi.ops().get(e * (u32)2);
            IROperand* ev = (IROperand*)phi.ops().get(e * (u32)2 + (u32)1);
            i64 k = (i64)0;
            IRInsn* ed = ev.kind() == (u8)OPK_USE ? (IRInsn*)defOf.get((Hashable*)ev.val()) : (IRInsn*)0;
            if (ed != (IRInsn*)0 && ed.isOp(opAdd) && ed.ops().count() == 2
                && ((IROperand*)ed.ops().get((u32)0)).kind() == (u8)OPK_USE && ((IROperand*)ed.ops().get((u32)0)).val() == pv
                && self.constValue(defOf, (IROperand*)ed.ops().get((u32)1), &k) && k > (i64)0)
                {
                step = k;
                latch = eb.blk();
                }
            else if (constValue(defOf, ev, &k))
                {
                start = k;
                haveStart = true;
                }
            }
        if (!haveStart || step == (i64)0 || latch == (IRBlock*)0)
            return false;
        // The test: pv < bound (or <=), the body on the true edge.
        IROperand* c0 = (IROperand*)H.term().ops().get((u32)0);
        IRInsn* g = c0.kind() == (u8)OPK_USE ? (IRInsn*)defOf.get((Hashable*)c0.val()) : (IRInsn*)0;
        if (g == (IRInsn*)0 || !g.isOp(opICmp) || g.ops().count() < 2 || g.pred() == (String*)0)
            return false;
        IROperand* g0 = (IROperand*)g.ops().get((u32)0);
        if (g0.kind() != (u8)OPK_USE || g0.val() != pv)
            return false;
        i64 bound = (i64)0;
        if (!self.constValue(defOf, (IROperand*)g.ops().get((u32)1), &bound))
            return false;
        String* pr = g.pred();
        bool lt = pr.equals(String.withCString("SLT")) || pr.equals(String.withCString("ULT"));
        bool le = pr.equals(String.withCString("SLE")) || pr.equals(String.withCString("ULE"));
        if (!lt && !le)
            return false;
        // The body is the true edge: it reaches the latch without passing
        // the header, and the false edge does not.
        IRBlock* T = ((IROperand*)H.term().ops().get((u32)1)).blk();
        IRBlock* F = ((IROperand*)H.term().ops().get((u32)2)).blk();
        if (!ppReaches(T, latch, H) || ppReaches(F, latch, H))
            return false;
        if (start < (i64)0 && (pr.equals(String.withCString("ULT")) || pr.equals(String.withCString("ULE"))))
            return false;
        lo[0] = start;
        hi[0] = le ? bound : bound - (i64)1;
        return hi[0] >= lo[0];
        }

    // A path from `from` to `to` that does not pass `stop`.
    final bool ppReaches(IRBlock* from, IRBlock* to, IRBlock* stop)
        {
        Array* seen = new Array();
        Array* work = new Array();
        work.add((Object*)from);
        while (work.count() > (u32)0)
            {
            IRBlock* b = (IRBlock*)work.get(work.count() - (u32)1);
            work.removeAt(work.count() - (u32)1);
            if (b == to)
                return true;
            if (b == stop || seen.indexOf((Object*)b) != (u32)$FFFFFFFF)
                continue;
            seen.add((Object*)b);
            IRInsn* t = b.term();
            if (t == (IRInsn*)0)
                continue;
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() == (u8)OPK_BLOCK)
                    work.add((Object*)o.blk());
                }
            }
        return false;
        }

    // A C module's array indices, widened by clang to i64 (`sext i32 %i`),
    // as the 32-bit values they were: a signed 32-bit index is sign-extended
    // where it is used, so that one is exact; a zero-extended one is taken
    // only when its value is known to be in [0, 2^31) (a counting loop's
    // counter). The vectoriser and the outliner then see the loop counter
    // itself as the index, as they do in an xc program.
    final void cNarrowIndices(IRModule* m)
        {
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            if (fn.blocks().count() == (u32)0)
                continue;
            Map* defOf = self.defMapAll(fn);
            _ppDefBlk = self.defBlockMap(fn);
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                    {
                    IRInsn* n = (IRInsn*)bb.insns().get(i);
                    if (!n.isOp(opElementAddr) || n.ops().count() != 2)
                        continue;
                    IROperand* io = (IROperand*)n.ops().get((u32)1);
                    if (io.kind() != (u8)OPK_USE || io.val() == (IRValue*)0)
                        continue;
                    IRInsn* x = (IRInsn*)defOf.get((Hashable*)io.val());
                    if (x == (IRInsn*)0 || x.ops().count() != (u32)1 || ((IROperand*)x.ops().get((u32)0)).kind() != (u8)OPK_USE)
                        continue;
                    IRValue* src = ((IROperand*)x.ops().get((u32)0)).val();
                    if (src == (IRValue*)0 || !IRType.is(src.ty(), tyI32))
                        continue;
                    bool ok = x.isOp(opSExt);
                    if (!ok && x.isOp(opZExt))
                        {
                        i64 lo = (i64)0;
                        i64 hi = (i64)0;
                        ok = ppIval(src, defOf, (u32)0, &lo, &hi) && lo >= (i64)0 && hi <= (i64)2147483647;
                        }
                    if (ok)
                        n.ops().set((u32)1, (Object*)IROperand.useVal(src));
                    }
                }
            _ppDefBlk = (Map*)0;
            }
        }

    final bool ppIsPinned(IRFunc* fn, IRValue* v)
        {
        for (u32 i = (u32)0; i < fn.pinned().count(); i = i + (u32)1)
            if (((IRPinned*)fn.pinned().get(i)).val() == v)
                return true;
        return false;
        }

    // inner: a phi in a header inside L, [acc (from outside that loop),
    // inner op x (from inside it)], with op one a reduction may use, x not
    // reading acc or inner, and nothing else using acc, inner or the update:
    // op, else 0.
    final String* ppNestedRedOf(IRFunc* fn, LRCLoop* L, IRInsn* inner, IRValue* acc, Map* defOf)
        {
        if (!inner.isOp(opPhi) || inner.ops().count() != 4 || inner.res() == (IRValue*)0)
            return (String*)0;
        IRValue* pv = inner.res();
        IROperand* v0 = (IROperand*)inner.ops().get((u32)1);
        IROperand* v1 = (IROperand*)inner.ops().get((u32)3);
        if (v0.kind() != (u8)OPK_USE || v1.kind() != (u8)OPK_USE)
            return (String*)0;
        IRValue* upd = (IRValue*)0;
        if (v0.val() == acc)
            upd = v1.val();
        else if (v1.val() == acc)
            upd = v0.val();
        else
            return (String*)0;
        IRInsn* u = (IRInsn*)defOf.get((Hashable*)upd);
        if (u == (IRInsn*)0 || u.ops().count() != 2 || !ppRedOp(u.opc()))
            return (String*)0;
        IROperand* a = (IROperand*)u.ops().get((u32)0);
        IROperand* b = (IROperand*)u.ops().get((u32)1);
        IROperand* x = (IROperand*)0;
        if (a.kind() == (u8)OPK_USE && a.val() == pv)
            x = b;
        else if (b.kind() == (u8)OPK_USE && b.val() == pv)
            x = a;
        // Or a tree of the operator holding the inner phi once.
        bool tree = x == (IROperand*)0 && ppAssocChainOf(u, pv, defOf) && !ppTreeReads(u, pv, acc, defOf);
        if (x == (IROperand*)0 && !tree)
            return (String*)0;
        if (x != (IROperand*)0 && x.kind() == (u8)OPK_USE && (ppDependsOn(x.val(), pv, defOf, (u32)0) || ppDependsOn(x.val(), acc, defOf, (u32)0)))
            return (String*)0;
        // The partial sums are used by the chain alone: acc by the inner phi
        // (and after the loop), the inner phi by the update and as acc's
        // next value, the update by the inner phi.
        Array* ua = self.aeUsersOf(fn, acc);
        for (u32 i = (u32)0; i < ua.count(); i = i + (u32)1)
            {
            IRInsn* w = (IRInsn*)ua.get(i);
            if (w != inner && w != (IRInsn*)defOf.get((Hashable*)acc) && ppInLoop(L, w))
                return (String*)0;
            }
        Array* up = self.aeUsersOf(fn, pv);
        for (u32 i = (u32)0; i < up.count(); i = i + (u32)1)
            {
            IRInsn* w = (IRInsn*)up.get(i);
            if (w != u && w != (IRInsn*)defOf.get((Hashable*)acc) && !(tree && ppInTree(u, w, defOf)))
                return (String*)0;
            }
        Array* uu = self.aeUsersOf(fn, upd);
        for (u32 i = (u32)0; i < uu.count(); i = i + (u32)1)
            if ((IRInsn*)uu.get(i) != inner)
                return (String*)0;
        return u.op();
        }

    // Whether insn u is a tree of its one (associative, commutative,
    // integer) operator whose leaves hold acc exactly once, as a leaf, the
    // others free of it; the inner nodes used only within the tree.
    final bool ppAssocChainOf(IRInsn* u, IRValue* acc, Map* defOf)
        {
        String* op = u.op();
        if (!op.equals(String.withCString("Add")) && !op.equals(String.withCString("Mul")) && !op.equals(String.withCString("And"))
            && !op.equals(String.withCString("Or")) && !op.equals(String.withCString("Xor")))
            return false;
        u32 hits = (u32)0;
        Array* work = new Array();
        work.add((Object*)u);
        for (u32 guard = (u32)0; work.count() > (u32)0 && guard < (u32)256; guard = guard + (u32)1)
            {
            IRInsn* n = (IRInsn*)work.get(work.count() - (u32)1);
            work.removeAt(work.count() - (u32)1);
            if (n.ops().count() != (u32)2)
                return false;
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                    continue;
                if (o.val() == acc)
                    {
                    hits = hits + (u32)1;
                    continue;
                    }
                IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
                if (d != (IRInsn*)0 && d.op().equals(op) && ppDependsOn(o.val(), acc, defOf, (u32)0))
                    {
                    work.add((Object*)d);
                    continue;
                    }
                if (ppDependsOn(o.val(), acc, defOf, (u32)0))
                    return false;
                }
            }
        return hits == (u32)1 && work.count() == (u32)0;
        }

    // Whether a leaf of u's tree (other than pv itself) reads pv or acc.
    final bool ppTreeReads(IRInsn* u, IRValue* pv, IRValue* acc, Map* defOf)
        {
        Array* work = new Array();
        work.add((Object*)u);
        while (work.count() > (u32)0)
            {
            IRInsn* n = (IRInsn*)work.get(work.count() - (u32)1);
            work.removeAt(work.count() - (u32)1);
            for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0 || o.val() == pv)
                    continue;
                IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
                if (d != (IRInsn*)0 && d.op().equals(u.op()) && ppDependsOn(o.val(), pv, defOf, (u32)0))
                    {
                    work.add((Object*)d);
                    continue;
                    }
                if (ppDependsOn(o.val(), acc, defOf, (u32)0))
                    return true;
                }
            }
        return false;
        }

    // Whether w is one of the inner nodes of u's operator tree (the path
    // from u down to the accumulator).
    final bool ppInTree(IRInsn* u, IRInsn* w, Map* defOf)
        {
        Array* work = new Array();
        work.add((Object*)u);
        for (u32 guard = (u32)0; work.count() > (u32)0 && guard < (u32)256; guard = guard + (u32)1)
            {
            IRInsn* n = (IRInsn*)work.get(work.count() - (u32)1);
            work.removeAt(work.count() - (u32)1);
            if (n == w)
                return true;
            for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                    continue;
                IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
                if (d != (IRInsn*)0 && d.op().equals(u.op()))
                    work.add((Object*)d);
                }
            }
        return false;
        }

    final bool ppInLoop(LRCLoop* L, IRInsn* w)
        {
        Array* body = L.body();
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)body.get(b);
            if (bb.insns().indexOf((Object*)w) != (u32)$FFFFFFFF || bb.phis().indexOf((Object*)w) != (u32)$FFFFFFFF
                || bb.term() == w)
                return true;
            }
        return false;
        }

    // Select(c, acc op x, acc) or Select(c, acc, acc op x), op one a
    // reduction may use and x not reading acc: op, else 0.
    final String* ppCondUpdateOf(IRInsn* sel, IRValue* acc, Map* defOf)
        {
        IROperand* tv = (IROperand*)0;
        IROperand* fv = (IROperand*)0;
        // Or not if-converted: the join's Phi [(then, acc op x), (else, acc)].
        if (sel.isOp(opPhi) && sel.ops().count() == 4)
            {
            tv = (IROperand*)sel.ops().get((u32)1);
            fv = (IROperand*)sel.ops().get((u32)3);
            }
        else if (sel.isOp(opSelect) && sel.ops().count() == 3)
            {
            tv = (IROperand*)sel.ops().get((u32)1);
            fv = (IROperand*)sel.ops().get((u32)2);
            }
        else
            return (String*)0;
        if (tv.kind() != (u8)OPK_USE || fv.kind() != (u8)OPK_USE)
            return (String*)0;
        IRValue* upd = (IRValue*)0;
        if (fv.val() == acc)
            upd = tv.val();
        else if (tv.val() == acc)
            upd = fv.val();
        else
            return (String*)0;
        IRInsn* u = (IRInsn*)defOf.get((Hashable*)upd);
        if (u == (IRInsn*)0 || u.ops().count() != 2 || !ppRedOp(u.opc()))
            return (String*)0;
        IROperand* a = (IROperand*)u.ops().get((u32)0);
        IROperand* b = (IROperand*)u.ops().get((u32)1);
        IROperand* other = (IROperand*)0;
        if (a.kind() == (u8)OPK_USE && a.val() == acc)
            other = b;
        else if (b.kind() == (u8)OPK_USE && b.val() == acc)
            other = a;
        if (other == (IROperand*)0)
            return (String*)0;
        if (other.kind() == (u8)OPK_USE && ppDependsOn(other.val(), acc, defOf, (u32)0))
            return (String*)0;
        return u.op();
        }

    // A running min or max: next = Select(cmp(x, acc), x, acc) in any of its
    // spellings (operands either way round, the branches either way). Says
    // "Max:S", "Min:U", "Max:F" ... or 0. x must not depend on acc.
    final String* ppMinMaxOf(IRInsn* sel, IRValue* acc, Map* defOf)
        {
        if (!sel.isOp(opSelect) || sel.ops().count() != 3)
            return (String*)0;
        IROperand* co = (IROperand*)sel.ops().get((u32)0);
        IROperand* tv = (IROperand*)sel.ops().get((u32)1);
        IROperand* fv = (IROperand*)sel.ops().get((u32)2);
        if (co.kind() != (u8)OPK_USE || tv.kind() != (u8)OPK_USE || fv.kind() != (u8)OPK_USE)
            return (String*)0;
        IRValue* x = (IRValue*)0;
        bool pickXWhenTrue = false;
        if (fv.val() == acc && tv.val() != acc)
            {
            x = tv.val();
            pickXWhenTrue = true;
            }
        else if (tv.val() == acc && fv.val() != acc)
            x = fv.val();
        else
            return (String*)0;
        if (ppDependsOn(x, acc, defOf, (u32)0))
            return (String*)0;
        IRInsn* c = (IRInsn*)defOf.get((Hashable*)co.val());
        if (c == (IRInsn*)0 || c.ops().count() != (u32)2
            || !(c.isOp(opICmp) || c.isOp(opFCmp)))
            return (String*)0;
        IROperand* l = (IROperand*)c.ops().get((u32)0);
        IROperand* r = (IROperand*)c.ops().get((u32)1);
        if (l.kind() != (u8)OPK_USE || r.kind() != (u8)OPK_USE)
            return (String*)0;
        // Is the condition "x is greater"?
        bool xLeft = false;
        if (l.val() == x && r.val() == acc)
            xLeft = true;
        else if (!(l.val() == acc && r.val() == x))
            return (String*)0;
        String* p = c.pred();
        bool gt = p.hasSuffix(String.withCString("GT")) || p.hasSuffix(String.withCString("GE"));
        bool lt = p.hasSuffix(String.withCString("LT")) || p.hasSuffix(String.withCString("LE"));
        if (!gt && !lt)
            return (String*)0;
        bool xGreater = xLeft ? gt : lt;
        // Taking x when it is greater is a max; when it is smaller, a min.
        bool isMax = pickXWhenTrue ? xGreater : !xGreater;
        String* kind = c.isOp(opFCmp) ? String.withCString("F")
                     : p.hasPrefix(String.withCString("U")) ? String.withCString("U") : String.withCString("S");
        return String.withFormat("%s:%s", isMax ? "Max" : "Min", kind.cString());
        }

    // gpuGlobal(self, name) (addr) or gpuGlobalBytes(self, name): for each
    // global the loop names, by name (parSameName), its address or its size;
    // else 0 / -1. A chain of Selects. Its name.
    final String* ppGpuGlobals(IRModule* m, String* stem, String* objT, IRFunc* run, bool addr)
        {
        String* u8p = String.withCString("Ptr(U8, unbanked)");
        String* vp = String.withCString("Ptr(Void, unbanked)");
        String* i64t = String.withCString("I64");
        String* rt = addr ? vp : i64t;
        IRFunc* F = new IRFunc();
        F.setName(String.withFormat(addr ? "%s$gpuGlobal" : "%s$gpuGlobalBytes", stem.cString()));
        F.setRet(rt);
        IRValue* sv = new IRValue(objT);
        IRValue* nm = new IRValue(u8p);
        IRValue* mem = new IRValue(String.withCString("Mem"));
        F.addParam(sv);
        F.addParam(nm);
        F.addParam(mem);
        IRBlock* b = new IRBlock(String.withCString("bb_entry"));
        IRValue* acc = (IRValue*)0;
        if (addr)
            {
            IRValue* z = ppEmit(b, String.withCString("Const"), i64t, IROperand.immI((i64)0, i64t), (IROperand*)0, (IROperand*)0);
            acc = ppEmit(b, String.withCString("IntToPtr"), vp, IROperand.useVal(z), (IROperand*)0, (IROperand*)0);
            }
        else
            acc = ppEmit(b, String.withCString("Const"), i64t, IROperand.immI((i64)0 - (i64)1, i64t), (IROperand*)0, (IROperand*)0);
        Array* seen = new Array();
        IRValue* mm = mem;
        for (u32 bb = (u32)0; bb < run.blocks().count(); bb = bb + (u32)1)
            {
            IRBlock* blk = (IRBlock*)run.blocks().get(bb);
            for (u32 i = (u32)0; i < blk.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)blk.insns().get(i);
                if (!n.isOp(opAddrOf) || n.ops().count() != 1)
                    continue;
                IROperand* o = (IROperand*)n.ops().get((u32)0);
                if (o.kind() != (u8)OPK_SYM)
                    continue;
                IRSymbol* g = self.symNamed(m, o.name());
                if (g == (IRSymbol*)0 || g.kind() != (u8)SYM_DATAGLOBAL)
                    continue;
                bool dup = false;
                for (u32 k = (u32)0; k < seen.count() && !dup; k = k + (u32)1)
                    dup = ((String*)seen.get(k)).equals(o.name());
                if (dup)
                    continue;
                seen.add((Object*)o.name());
                Array* nb = new Array();
                for (u32 k = (u32)0; k < o.name().byteLength(); k = k + (u32)1)
                    nb.add((Object*)Number.with((u32)o.name().byteAt(k)));
                nb.add((Object*)Number.with((u32)0));
                String* sn = String.withFormat("%s$g%u%s", stem.cString(), seen.count(), addr ? "a" : "b");
                m.addSym(IRSymbol.stringLit(sn, nb));
                IRValue* lit = ppEmit(b, String.withCString("AddrOf"), u8p, IROperand.sym(sn), (IROperand*)0, (IROperand*)0);
                IRValue* same = ppCall(b, String.withCString("parSameName"), String.withCString("Bool"),
                                       IROperand.useVal(nm), IROperand.useVal(lit), (IROperand*)0, mm);
                mm = _ppLastMem;
                IRValue* v = (IRValue*)0;
                if (addr)
                    {
                    IRValue* ga = ppEmit(b, String.withCString("AddrOf"), n.res().ty(), IROperand.sym(o.name()), (IROperand*)0, (IROperand*)0);
                    v = ppEmit(b, String.withCString("Bitcast"), vp, IROperand.useVal(ga), (IROperand*)0, (IROperand*)0);
                    }
                else
                    {
                    u32 size = (u32)0;
                    String* gt = g.globalTy();
                    if (gt != (String*)0 && IRType.isAgg(gt))
                        {
                        u32 id = (u32)0;
                        for (u32 k = (u32)4; k < gt.byteLength() && gt.byteAt(k) >= (u8)'0' && gt.byteAt(k) <= (u8)'9'; k = k + (u32)1)
                            id = id * (u32)10 + (u32)(gt.byteAt(k) - (u8)'0');
                        if (id < m.layouts().count())
                            size = ((IRLayout*)m.layouts().get(id)).size();
                        }
                    else
                        size = IRType.bytes(gt);
                    v = ppEmit(b, String.withCString("Const"), i64t, IROperand.immI((i64)size, i64t), (IROperand*)0, (IROperand*)0);
                    }
                acc = ppEmit(b, String.withCString("Select"), rt, IROperand.useVal(same), IROperand.useVal(v), IROperand.useVal(acc));
                }
            }
        IRInsn* r = IRInsn.with(String.withCString("Return"));
        r.add(IROperand.useVal(acc));
        r.add(IROperand.useVal(mm));
        b.setTerm(r);
        F.addBlock(b);
        m.addFunc(F);
        m.addSym(IRSymbol.func(F.name(), String.withFormat("(%s, %s) -> %s", objT.cString(), u8p.cString(), rt.cString()), false, false));
        return F.name();
        }

    // gpuLength(self, k): for capture k (record field 3 + k) a pointer, the bytes from
    // it to the end of its heap block (Par.spanOf, as a generated block's);
    // -1 for any other field. Its name.
    final String* ppGpuLength(IRModule* m, String* stem, String* objT, String* recT, Array* liveIns)
        {
        String* i64t = String.withCString("I64");
        String* u8p = String.withCString("Ptr(U8, unbanked)");
        IRFunc* F = new IRFunc();
        F.setName(String.withFormat("%s$gpuLength", stem.cString()));
        F.setRet(i64t);
        IRValue* sv = new IRValue(objT);
        IRValue* k = new IRValue(String.withCString("I32"));
        IRValue* mem = new IRValue(String.withCString("Mem"));
        F.addParam(sv);
        F.addParam(k);
        F.addParam(mem);
        IRBlock* b = new IRBlock(String.withCString("bb_entry"));
        IRValue* acc = ppEmit(b, String.withCString("Const"), i64t, IROperand.immI((i64)0 - (i64)1, i64t), (IROperand*)0, (IROperand*)0);
        IRValue* mm = mem;
        IRValue* rec = (IRValue*)0;
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            {
            String* t = ((IRValue*)liveIns.get(i)).ty();
            if (!IRType.isPtr(t))
                continue;
            u32 comma = t.indexOfByte((u8)',');
            u32 es = comma == (u32)$FFFFFFFF ? (u32)0 : IRType.bytes(t.substringBytes((u32)4, comma - (u32)4));
            if (es == (u32)0)
                continue;
            if (rec == (IRValue*)0)
                {
                IRValue* cb = ppCall(b, String.withCString("ParFnChunk$ctx"), u8p, IROperand.useVal(sv), (IROperand*)0, (IROperand*)0, mm);
                mm = _ppLastMem;
                rec = ppEmit(b, String.withCString("Bitcast"), recT, IROperand.useVal(cb), (IROperand*)0, (IROperand*)0);
                }
            IRValue* p = ppFieldLoad(b, rec, (u32)3 + i, t, mm);
            mm = _ppLastMem;
            IRValue* pv = ppEmit(b, String.withCString("Bitcast"), String.withCString("Ptr(Void, unbanked)"), IROperand.useVal(p), (IROperand*)0, (IROperand*)0);
            IRValue* esv = ppEmit(b, String.withCString("Const"), i64t, IROperand.immI((i64)es, i64t), (IROperand*)0, (IROperand*)0);
            IRValue* no = ppEmit(b, String.withCString("Const"), String.withCString("Bool"), IROperand.immI((i64)0, String.withCString("Bool")), (IROperand*)0, (IROperand*)0);
            IRValue* sp = ppCall(b, String.withCString("Par$spanOf"), i64t, IROperand.useVal(pv), IROperand.useVal(esv), IROperand.useVal(no), mm);
            mm = _ppLastMem;
            // An array the call site compares by range with every stored one
            // (ppOverlapGuard), in a heap block the runtime cannot size:
            // PAR_LEN_CHECKED_AT_CALL, which tells the runtime's own overlap
            // check (ParDevice.bufferOverlap) that the block's call site has
            // checked it. A device still needs a length, and takes none at
            // or below 0.
            if (_ppChk != (Array*)0 && i < _ppChk.count() && ((Number*)_ppChk.get(i)).asU32() != (u32)0)
                {
                IRValue* z = ppEmit(b, String.withCString("Const"), i64t, IROperand.immI((i64)0, i64t), (IROperand*)0, (IROperand*)0);
                IRValue* neg = ppCmp(b, String.withCString("SLT"), sp, z);
                IRValue* m2 = ppEmit(b, String.withCString("Const"), i64t, IROperand.immI((i64)PAR_LEN_CHECKED_AT_CALL, i64t), (IROperand*)0, (IROperand*)0);
                sp = ppEmit(b, String.withCString("Select"), i64t, IROperand.useVal(neg), IROperand.useVal(m2), IROperand.useVal(sp));
                }
            // The runtime asks by capture: the kernel printers' `buf=off:k:es`
            // gives the field's index less the record's prefix (word, lo,
            // hi), so live-in i is k = i, not its field index 3 + i.
            IRValue* fk = ppEmit(b, String.withCString("Const"), String.withCString("I32"), IROperand.immI((i64)i, String.withCString("I32")), (IROperand*)0, (IROperand*)0);
            IRValue* is = ppCmp(b, String.withCString("EQ"), k, fk);
            acc = ppEmit(b, String.withCString("Select"), i64t, IROperand.useVal(is), IROperand.useVal(sp), IROperand.useVal(acc));
            }
        IRInsn* r = IRInsn.with(String.withCString("Return"));
        r.add(IROperand.useVal(acc));
        r.add(IROperand.useVal(mm));
        b.setTerm(r);
        F.addBlock(b);
        m.addFunc(F);
        m.addSym(IRSymbol.func(F.name(), String.withFormat("(%s, I32) -> I64", objT.cString()), false, false));
        return F.name();
        }

    // _ppRO for the block being made: per live-in, 1 when the loop reads
    // through it and never stores through it. Each base ppParMemoryOk noted
    // (_ppGBase) is followed through the casts made of it back to the value
    // it came from; a store through a base that leads to no live-in (nor a
    // global) makes every answer 0.
    final void ppReadOnlyCaptures(Array* liveIns, Map* defOf)
        {
        _ppRO = new Array();
        _ppChk = new Array();
        Array* read = new Array();
        Array* stored = new Array();
        // Per live-in: 1 while every array through it is one the call site
        // compares by range with each stored one (_ppRangeB), 0 once another is.
        Array* ranged = new Array();
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            {
            read.add((Object*)Number.with((u32)0));
            stored.add((Object*)Number.with((u32)0));
            ranged.add((Object*)Number.with((u32)1));
            }
        bool unknown = false;
        for (u32 g = (u32)0; _ppGBase != (Array*)0 && g < _ppGBase.count(); g = g + (u32)1)
            {
            IRValue* b = (IRValue*)_ppGBase.get(g);
            bool st = ((Number*)_ppGStored.get(g)).asU32() != (u32)0;
            u32 at = liveIns.indexOf((Object*)b);
            for (u32 d = (u32)0; d < (u32)8 && at == (u32)$FFFFFFFF && b != (IRValue*)0; d = d + (u32)1)
                {
                IRInsn* def = (IRInsn*)defOf.get((Hashable*)b);
                if (def == (IRInsn*)0 || !def.isOp(opBitcast) || def.ops().count() != 1
                    || ((IROperand*)def.ops().get((u32)0)).kind() != (u8)OPK_USE)
                    break;
                b = ((IROperand*)def.ops().get((u32)0)).val();
                at = liveIns.indexOf((Object*)b);
                }
            if (at == (u32)$FFFFFFFF)
                {
                if (st && !((String*)_ppGKeys.get(g)).hasPrefix(String.withCString("@")))
                    unknown = true;
                continue;
                }
            read.set(at, (Object*)Number.with((u32)1));
            if (st)
                stored.set(at, (Object*)Number.with((u32)1));
            if (!self.ppInRangeB(g))
                ranged.set(at, (Object*)Number.with((u32)0));
            }
        // A pointer the loop never stores through is read-only, whether it
        // reads through it or only uses its value (a std::vector's end, for
        // its size): the runtime's overlap check took such an end pointer, of
        // no known span, as possibly written (#705). Any store through a base
        // that leads to no live-in has made every answer 0 (unknown).
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            _ppRO.add((Object*)Number.with(!unknown && ((Number*)stored.get(i)).asU32() == (u32)0 ? (u32)1 : (u32)0));
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            _ppChk.add((Object*)Number.with(((Number*)_ppRO.get(i)).asU32() != (u32)0
                                            && ((Number*)ranged.get(i)).asU32() != (u32)0 ? (u32)1 : (u32)0));
        }

    // The address of the std::vector object whose begin pointer base is: a
    // Load the C/C++ reader marked vecBegin (clang's TBAA says it reads a
    // vector's field 0), through casts, with an address no block of the
    // loop defines; else 0 (#705).
    final IRValue* ppVectorObject(IRValue* base, Map* defOf, Map* defBlk, Array* body)
        {
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)base);
        for (u32 k = (u32)0; k < (u32)8 && d != (IRInsn*)0 && d.isOp(opBitcast) && d.ops().count() == (u32)1
                             && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE; k = k + (u32)1)
            d = (IRInsn*)defOf.get((Hashable*)((IROperand*)d.ops().get((u32)0)).val());
        if (d == (IRInsn*)0 || !d.isOp(opLoad) || !d.vecBegin() || d.ops().count() < (u32)1)
            return (IRValue*)0;
        IROperand* a = (IROperand*)d.ops().get((u32)0);
        if (a.kind() != (u8)OPK_USE || a.val() == (IRValue*)0)
            return (IRValue*)0;
        IRBlock* db = (IRBlock*)defBlk.get((Hashable*)a.val());
        if (db != (IRBlock*)0 && self.hasBlock(body, db))
            return (IRValue*)0;
        IRBlock* lb = (IRBlock*)defBlk.get((Hashable*)d.res());
        if (lb != (IRBlock*)0 && self.hasBlock(body, lb))
            return (IRValue*)0;
        return a.val();
        }

    // Whether array g (of _ppGBase) is one the call site compares by range
    // with each stored array (_ppRangeB, or a vector's _ppVecB).
    final bool ppInRangeB(u32 g)
        {
        for (u32 p = (u32)0; _ppRangeB != (Array*)0 && p < _ppRangeB.count(); p = p + (u32)1)
            if (((Number*)_ppRangeB.get(p)).asU32() == g)
                return true;
        for (u32 p = (u32)0; _ppVecB != (Array*)0 && p < _ppVecB.count(); p = p + (u32)1)
            if (((Number*)_ppVecB.get(p)).asU32() == g)
                return true;
        return false;
        }

    // _ppWW for the block being made: per live-in, 1 when the loop (a header
    // and one body block, no branch inside) stores through it once, at the
    // item's own element, and never reads through it. Every element of the
    // chunk's range is then written before anything could read it, so a GPU
    // run need not send its old contents (the runtime still checks that the
    // run covers the whole buffer).
    final void ppWrittenWholeCaptures(LRCLoop* L, Array* liveIns, IRValue* iv, Map* defOf)
        {
        _ppWW = new Array();
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            _ppWW.add((Object*)Number.with((u32)0));
        Array* body = L.body();
        if (body.count() != (u32)2)
            return;
        IRBlock* B = (IRBlock*)body.get((u32)0) == L.header() ? (IRBlock*)body.get((u32)1) : (IRBlock*)body.get((u32)0);
        Array* stores = new Array();
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            stores.add((Object*)Number.with((u32)0));
        Array* bad = new Array();
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            bad.add((Object*)Number.with((u32)0));
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)body.get(b);
            for (u32 k = (u32)0; k < bb.insns().count(); k = k + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(k);
                if (!(n.isOp(opLoad) || n.isOp(opStore) || n.opHas(OPF_CALL)))
                    continue;
                if (n.opHas(OPF_CALL))
                    return;
                IROperand* ao = (IROperand*)n.ops().get((u32)0);
                if (ao.kind() != (u8)OPK_USE)
                    continue;
                // The capture the address is into, and whether at [iv].
                bool atIv = false;
                IRValue* a = ao.val();
                IRInsn* ea = (IRInsn*)defOf.get((Hashable*)a);
                if (ea != (IRInsn*)0 && ea.isOp(opElementAddr) && ea.ops().count() == (u32)2)
                    {
                    IROperand* ix = (IROperand*)ea.ops().get((u32)1);
                    IRValue* iv2 = ix.kind() == (u8)OPK_USE ? ix.val() : (IRValue*)0;
                    for (u32 d = (u32)0; d < (u32)3 && iv2 != (IRValue*)0 && iv2 != iv; d = d + (u32)1)
                        {
                        IRInsn* w = (IRInsn*)defOf.get((Hashable*)iv2);
                        if (w == (IRInsn*)0 || !(w.isOp(opZExt) || w.isOp(opSExt) || w.isOp(opTrunc))
                            || ((IROperand*)w.ops().get((u32)0)).kind() != (u8)OPK_USE)
                            break;
                        iv2 = ((IROperand*)w.ops().get((u32)0)).val();
                        }
                    atIv = iv2 == iv;
                    a = ((IROperand*)ea.ops().get((u32)0)).kind() == (u8)OPK_USE ? ((IROperand*)ea.ops().get((u32)0)).val() : (IRValue*)0;
                    }
                u32 at = a != (IRValue*)0 ? liveIns.indexOf((Object*)a) : (u32)$FFFFFFFF;
                for (u32 d = (u32)0; d < (u32)8 && at == (u32)$FFFFFFFF && a != (IRValue*)0; d = d + (u32)1)
                    {
                    IRInsn* def = (IRInsn*)defOf.get((Hashable*)a);
                    if (def == (IRInsn*)0 || !def.isOp(opBitcast) || ((IROperand*)def.ops().get((u32)0)).kind() != (u8)OPK_USE)
                        break;
                    a = ((IROperand*)def.ops().get((u32)0)).val();
                    at = liveIns.indexOf((Object*)a);
                    }
                if (at == (u32)$FFFFFFFF)
                    continue;
                // A read of the item's own element after the item stored it
                // reads the new value (a fused loop's intermediate).
                bool readOwnNew = n.isOp(opLoad) && bb == B && atIv && ((Number*)stores.get(at)).asU32() > (u32)0;
                if (readOwnNew)
                    continue;
                if (n.isOp(opLoad) || bb != B || !atIv)
                    bad.set(at, (Object*)Number.with((u32)1));
                else
                    stores.set(at, (Object*)Number.with(((Number*)stores.get(at)).asU32() + (u32)1));
                }
            }
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            if (((Number*)bad.get(i)).asU32() == (u32)0 && ((Number*)stores.get(i)).asU32() >= (u32)1)
                _ppWW.set(i, (Object*)Number.with((u32)1));
        }

    // gpuWritesAllOwn(self, k): true for capture k when _ppWW says the loop
    // writes it whole: its old contents need not reach the device.
    final String* ppGpuWritesAllOwn(IRModule* m, String* stem, String* objT, Array* liveIns)
        {
        String* boolT = String.withCString("Bool");
        IRFunc* F = new IRFunc();
        F.setName(String.withFormat("%s$gpuWritesAllOwn", stem.cString()));
        F.setRet(boolT);
        IRValue* sv = new IRValue(objT);
        IRValue* k = new IRValue(String.withCString("I32"));
        IRValue* mem = new IRValue(String.withCString("Mem"));
        F.addParam(sv);
        F.addParam(k);
        F.addParam(mem);
        IRBlock* b = new IRBlock(String.withCString("bb_entry"));
        IRValue* acc = ppEmit(b, String.withCString("Const"), boolT, IROperand.immI((i64)0, boolT), (IROperand*)0, (IROperand*)0);
        for (u32 i = (u32)0; _ppWW != (Array*)0 && i < liveIns.count() && i < _ppWW.count(); i = i + (u32)1)
            {
            if (((Number*)_ppWW.get(i)).asU32() == (u32)0)
                continue;
            IRValue* fk = ppEmit(b, String.withCString("Const"), String.withCString("I32"), IROperand.immI((i64)i, String.withCString("I32")), (IROperand*)0, (IROperand*)0);
            IRValue* is = ppCmp(b, String.withCString("EQ"), k, fk);
            IRValue* yes = ppEmit(b, String.withCString("Const"), boolT, IROperand.immI((i64)1, boolT), (IROperand*)0, (IROperand*)0);
            acc = ppEmit(b, String.withCString("Select"), boolT, IROperand.useVal(is), IROperand.useVal(yes), IROperand.useVal(acc));
            }
        IRInsn* r = IRInsn.with(String.withCString("Return"));
        r.add(IROperand.useVal(acc));
        r.add(IROperand.useVal(mem));
        b.setTerm(r);
        F.addBlock(b);
        m.addFunc(F);
        m.addSym(IRSymbol.func(F.name(), String.withFormat("(%s, I32) -> Bool", objT.cString()), false, false));
        return F.name();
        }

    // gpuReadsOnly(self, k): true for capture k (a pointer) when the loop only
    // reads through it, so a GPU run need not copy it back. Copying back an
    // array the block never wrote is wasted traffic, and into read-only
    // memory (a string literal, a const table) it faults (#156). The answers
    // are _ppRO's, which ppReadOnlyCaptures works out from the loop's own
    // memory analysis.
    final String* ppGpuReadsOnly(IRModule* m, String* stem, String* objT, Array* liveIns)
        {
        String* boolT = String.withCString("Bool");
        IRFunc* F = new IRFunc();
        F.setName(String.withFormat("%s$gpuReadsOnly", stem.cString()));
        F.setRet(boolT);
        IRValue* sv = new IRValue(objT);
        IRValue* k = new IRValue(String.withCString("I32"));
        IRValue* mem = new IRValue(String.withCString("Mem"));
        F.addParam(sv);
        F.addParam(k);
        F.addParam(mem);
        IRBlock* b = new IRBlock(String.withCString("bb_entry"));
        IRValue* acc = ppEmit(b, String.withCString("Const"), boolT, IROperand.immI((i64)0, boolT), (IROperand*)0, (IROperand*)0);
        for (u32 i = (u32)0; _ppRO != (Array*)0 && i < liveIns.count() && i < _ppRO.count(); i = i + (u32)1)
            {
            if (((Number*)_ppRO.get(i)).asU32() == (u32)0)
                continue;
            IRValue* fk = ppEmit(b, String.withCString("Const"), String.withCString("I32"), IROperand.immI((i64)i, String.withCString("I32")), (IROperand*)0, (IROperand*)0);
            IRValue* is = ppCmp(b, String.withCString("EQ"), k, fk);
            IRValue* yes = ppEmit(b, String.withCString("Const"), boolT, IROperand.immI((i64)1, boolT), (IROperand*)0, (IROperand*)0);
            acc = ppEmit(b, String.withCString("Select"), boolT, IROperand.useVal(is), IROperand.useVal(yes), IROperand.useVal(acc));
            }
        IRInsn* r = IRInsn.with(String.withCString("Return"));
        r.add(IROperand.useVal(acc));
        r.add(IROperand.useVal(mem));
        b.setTerm(r);
        F.addBlock(b);
        m.addFunc(F);
        m.addSym(IRSymbol.func(F.name(), String.withFormat("(%s, I32) -> Bool", objT.cString()), false, false));
        return F.name();
        }

    // Whether accumulator phi's value, or a value on its update chain (from
    // the phi to the value carried back), is read in loop L by anything off
    // that chain.
    final bool ppAccReadInLoop(LRCLoop* L, IRInsn* phi, Map* defOf)
        {
        IRValue* nx = ppPhiIn(phi, L, true);
        if (nx == (IRValue*)0)
            return false;
        // The chain: every loop value the carried value is computed from that
        // depends on the phi.
        Map* chain = new Map();
        chain.set((Hashable*)phi.res(), (Object*)phi.res());
        Array* work = new Array();
        work.add((Object*)nx);
        Map* seen = new Map();
        for (u32 w = (u32)0; w < work.count(); w = w + (u32)1)
            {
            IRValue* v = (IRValue*)work.get(w);
            if (seen.get((Hashable*)v) != (Object*)0)
                continue;
            seen.set((Hashable*)v, (Object*)v);
            if (v != phi.res() && !ppDependsOn(v, phi.res(), defOf, (u32)0))
                continue;
            chain.set((Hashable*)v, (Object*)v);
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
            if (d == (IRInsn*)0 || !ppInLoop(L, d))
                continue;
            for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)d.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                    work.add((Object*)o.val());
                }
            }
        Array* body = L.body();
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            Array* all = ppAllInsns((IRBlock*)body.get(b));
            for (u32 q = (u32)0; q < all.count(); q = q + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(q);
                if (n == phi || (n.res() != (IRValue*)0 && chain.get((Hashable*)n.res()) != (Object*)0))
                    continue;
                for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)n.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && chain.get((Hashable*)o.val()) != (Object*)0)
                        return true;
                    }
                }
            }
        return false;
        }

    // A reduction's operator as the parser's placeholder words spell it.
    static String* ppRedWord(String* op)
        {
        if (op.equals(String.withCString("Add")) || op.equals(String.withCString("FAdd")))
            return String.withCString("+");
        if (op.equals(String.withCString("Mul")) || op.equals(String.withCString("FMul")))
            return String.withCString("*");
        if (op.equals(String.withCString("Xor")))
            return String.withCString("^");
        if (op.equals(String.withCString("Or")))
            return String.withCString("|");
        if (op.equals(String.withCString("And")))
            return String.withCString("&");
        if (op.hasPrefix(String.withCString("Min:")))
            return String.withCString("min");
        return String.withCString("max");
        }

    // The operators an accumulator may be updated by: associative and
    // commutative, so partial results fold in any order (FAdd and FMul only
    // reach here under :goal(speed), which Propose's verdict checks).
    // A running total (#272): an accumulator whose reads outside its own
    // chain are only stores of it, before or after its step (through a Trunc
    // for + | & ^), made at every iteration, at the iteration's
    // element of an array from outside the loop, which the loop neither
    // reads nor writes otherwise and no call in it can reach. Fills
    // _ppScanSt.
    final bool ppScanOk(LRCLoop* L, IRInsn* phi, String* op, IRInsn* iv, Map* defOf)
        {
        bool mm = op.hasPrefix(String.withCString("Min:")) || op.hasPrefix(String.withCString("Max:"));
        bool fadd = op.equals(String.withCString("FAdd"));
        if (!mm && !fadd && !op.equals(String.withCString("Add")) && !op.equals(String.withCString("Or"))
            && !op.equals(String.withCString("And")) && !op.equals(String.withCString("Xor")))
            return false;
        if (mm && op.byteAt((u32)4) == (u8)'F')
            return false;
        IRValue* nx = ppPhiIn(phi, L, true);
        if (nx == (IRValue*)0 || L.latch() == (IRBlock*)0)
            return false;
        Map* chain = new Map();
        chain.set((Hashable*)phi.res(), (Object*)phi.res());
        Array* work = new Array();
        work.add((Object*)nx);
        Map* seen = new Map();
        for (u32 w = (u32)0; w < work.count(); w = w + (u32)1)
            {
            IRValue* v = (IRValue*)work.get(w);
            if (seen.get((Hashable*)v) != (Object*)0)
                continue;
            seen.set((Hashable*)v, (Object*)v);
            if (v != phi.res() && !ppDependsOn(v, phi.res(), defOf, (u32)0))
                continue;
            chain.set((Hashable*)v, (Object*)v);
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
            if (d == (IRInsn*)0 || !ppInLoop(L, d))
                continue;
            for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)d.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0)
                    work.add((Object*)o.val());
                }
            }
        // The values a store may write: the accumulator before or after its
        // step, or one of those cut to a narrower integer.
        Map* vals = new Map();
        vals.set((Hashable*)phi.res(), (Object*)phi.res());
        vals.set((Hashable*)nx, (Object*)nx);
        Array* body = L.body();
        Array* truncs = new Array();
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            Array* all = ppAllInsns((IRBlock*)body.get(b));
            for (u32 q = (u32)0; q < all.count(); q = q + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(q);
                if (!mm && !fadd && n.isOp(opTrunc) && n.res() != (IRValue*)0 && n.ops().count() == 1
                    && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_USE
                    && (((IROperand*)n.ops().get((u32)0)).val() == phi.res() || ((IROperand*)n.ops().get((u32)0)).val() == nx))
                    {
                    vals.set((Hashable*)n.res(), (Object*)n.res());
                    truncs.add((Object*)n);
                    }
                }
            }
        Array* stores = new Array();
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            Array* all = ppAllInsns((IRBlock*)body.get(b));
            for (u32 q = (u32)0; q < all.count(); q = q + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(q);
                if (n == phi || (n.res() != (IRValue*)0 && chain.get((Hashable*)n.res()) != (Object*)0)
                    || truncs.indexOf((Object*)n) != (u32)$FFFFFFFF)
                    continue;
                bool reads = false;
                for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)n.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && (chain.get((Hashable*)o.val()) != (Object*)0 || vals.get((Hashable*)o.val()) != (Object*)0))
                        reads = true;
                    }
                if (!reads)
                    continue;
                if (!n.isOp(opStore) || n.ops().count() < 3)
                    return false;
                IROperand* ao = (IROperand*)n.ops().get((u32)0);
                IROperand* vo = (IROperand*)n.ops().get((u32)1);
                if (ao.kind() != (u8)OPK_USE || vo.kind() != (u8)OPK_USE || vals.get((Hashable*)vo.val()) == (Object*)0
                    || chain.get((Hashable*)ao.val()) != (Object*)0 || vals.get((Hashable*)ao.val()) != (Object*)0)
                    return false;
                if (!ppScanEveryIter(L, (IRBlock*)body.get(b)))
                    return false;
                // At [i] of an array from outside the loop.
                IRInsn* ea = (IRInsn*)defOf.get((Hashable*)ao.val());
                if (ea == (IRInsn*)0 || !ea.isOp(opElementAddr) || ea.ops().count() != 2)
                    return false;
                IROperand* io = (IROperand*)ea.ops().get((u32)1);
                if (io.kind() != (u8)OPK_USE)
                    return false;
                IRValue* x = io.val();
                IRInsn* xd = (IRInsn*)defOf.get((Hashable*)x);
                if (xd != (IRInsn*)0 && (xd.isOp(opSExt) || xd.isOp(opZExt))
                    && xd.ops().count() == (u32)1 && ((IROperand*)xd.ops().get((u32)0)).kind() == (u8)OPK_USE)
                    x = ((IROperand*)xd.ops().get((u32)0)).val();
                if (x != iv.res())
                    return false;
                IRValue* bv = ppScanBase(n, defOf);
                if (bv == (IRValue*)0)
                    return false;
                IRInsn* bd = (IRInsn*)defOf.get((Hashable*)bv);
                if (bd != (IRInsn*)0 && ppInLoop(L, bd) && !bd.isOp(opLoad))
                    return false;
                if (ppScanBits(vo.val().ty()) < (i64)0)
                    return false;
                if ((mm || fadd) && !vo.val().ty().equals(phi.res().ty()))
                    return false;
                stores.add((Object*)n);
                }
            }
        if (stores.count() == (u32)0)
            return false;
        // Nothing else in the loop touches those arrays, and nothing it calls can.
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            Array* all = ppAllInsns((IRBlock*)body.get(b));
            for (u32 q = (u32)0; q < all.count(); q = q + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(q);
                if (n.isOp(opCall))
                    return false;
                if (stores.indexOf((Object*)n) != (u32)$FFFFFFFF)
                    continue;
                if (!n.isOp(opLoad) && !n.isOp(opStore))
                    continue;
                IROperand* ao = (IROperand*)n.ops().get((u32)0);
                if (ao.kind() != (u8)OPK_USE)
                    continue;
                IRValue* r = ppScanRoot(ao.val(), defOf);
                for (u32 t = (u32)0; t < stores.count(); t = t + (u32)1)
                    if (r == ppScanBase((IRInsn*)stores.get(t), defOf))
                        return false;
                }
            }
        _ppScanSt = stores;
        return true;
        }
    // Whether block b runs at every iteration: it is on the unconditional
    // path from the exit test's way into the loop to the latch.
    final bool ppScanEveryIter(LRCLoop* L, IRBlock* b)
        {
        IRBlock* h = L.header();
        if (b == h)
            return true;
        IRInsn* t = h.term();
        if (t == (IRInsn*)0 || !t.isOp(opCondBranch) || t.ops().count() < 3
            || ((IROperand*)t.ops().get((u32)1)).kind() != (u8)OPK_BLOCK)
            return false;
        IRBlock* c = ((IROperand*)t.ops().get((u32)1)).blk();
        for (u32 k = (u32)0; k < (u32)64 && c != (IRBlock*)0; k = k + (u32)1)
            {
            if (c == b)
                return true;
            if (c == L.latch())
                return false;
            IRInsn* ct = c.term();
            if (ct == (IRInsn*)0 || !ct.isOp(opBranch) || ct.ops().count() < 1
                || ((IROperand*)ct.ops().get((u32)0)).kind() != (u8)OPK_BLOCK)
                return false;
            c = ((IROperand*)ct.ops().get((u32)0)).blk();
            }
        return false;
        }
    // The array a running total's store writes: its ElementAddr's base,
    // through casts (the C path's untyped pointer, cast in the loop).
    final IRValue* ppScanBase(IRInsn* st, Map* defOf)
        {
        IROperand* ao = (IROperand*)st.ops().get((u32)0);
        if (ao.kind() != (u8)OPK_USE)
            return (IRValue*)0;
        IRInsn* ea = (IRInsn*)defOf.get((Hashable*)ao.val());
        if (ea == (IRInsn*)0 || !ea.isOp(opElementAddr))
            return (IRValue*)0;
        IROperand* bo = (IROperand*)ea.ops().get((u32)0);
        if (bo.kind() != (u8)OPK_USE)
            return (IRValue*)0;
        IRValue* v = bo.val();
        for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
            {
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
            if (d == (IRInsn*)0 || !d.isOp(opBitcast) || d.ops().count() != 1
                || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_USE)
                break;
            v = ((IROperand*)d.ops().get((u32)0)).val();
            }
        return v;
        }
    // An address's root: through ElementAddr, FieldAddr and Bitcast.
    final IRValue* ppScanRoot(IRValue* a, Map* defOf)
        {
        for (u32 k = (u32)0; k < (u32)16; k = k + (u32)1)
            {
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)a);
            if (d == (IRInsn*)0 || d.ops().count() == (u32)0 || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_USE)
                return a;
            if (!d.isOp(opElementAddr) && !d.isOp(opFieldAddr)
                && !d.isOp(opBitcast))
                return a;
            a = ((IROperand*)d.ops().get((u32)0)).val();
            }
        return a;
        }
    // fixRange's element bits for an IR type: size as log2, 4 signed, 8
    // float; -1 for a type it does not take.
    final i64 ppScanBits(String* ty)
        {
        u32 w = IRType.bytes(ty);
        i64 lg = w == (u32)1 ? (i64)0 : w == (u32)2 ? (i64)1 : w == (u32)4 ? (i64)2 : w == (u32)8 ? (i64)3 : (i64)-1;
        if (lg < (i64)0)
            return (i64)-1;
        if (ty.hasPrefix(String.withCString("F")))
            return w >= (u32)4 ? lg | (i64)8 : (i64)-1;
        if (ty.hasPrefix(String.withCString("I")))
            return lg | (i64)4;
        if (ty.hasPrefix(String.withCString("U")))
            return lg;
        return (i64)-1;
        }

    static bool ppRedOp(u16 op)
        {
        return op == opAdd || op == opFAdd
            || op == opMul || op == opFMul
            || op == opXor || op == opOr
            || op == opAnd;
        }

    // ── IR outlining, stage 3: a block the par runtime runs ─────────────────
    // The loop becomes ParOut$<n>$body(self, ctx, lo, hi), a method of a class
    // that is ParFnChunk with its own vtable (Par.xc): the captured values
    // and the reductions' accumulators are a byte record (ctx), resetCtx sets
    // a copy's accumulators to their identities and mergeCtx folds one
    // record's into another's. The call site makes the chunk, fills the record,
    // and calls Par.run over the loop's range. Taken only where that is
    // plainly right, on a 64-bit target with the runtime in the program:
    //   * the induction variable steps by 1 from a value set before the loop,
    //     and the exit test is i < b or i <= b with b from outside the loop;
    //   * every other carried value is an accumulator updated by +, and only
    //     accumulators (no induction variable) are read after the loop;
    //   * every store is to element [i] of an array from outside the loop, and
    //     an array that is stored to is read only at [i];
    //   * no calls, and two arrays the loop touches are either the same value
    //     or two different globals (pointers that may overlap need a check at
    //     run time, which is the next piece).
    // Anything else stays the serial outline (stages 1-2).
    // A function symbol's return type: what follows `-> ` in its signature,
    // or 0.
    static String* ppSigRet(IRSymbol* s)
        {
        if (s == (IRSymbol*)0 || s.signature() == (String*)0)
            return (String*)0;
        String* g = s.signature();
        u32 at = g.byteIndexOf(String.withCString("-> "));
        if (at == String.notFound())
            return (String*)0;
        return g.substringFromByte(at + (u32)3).trimmed();
        }

    // The product of the trips of the loops inside a loop's body (each inner
    // header: a block past H with phis, ending in a counted test against a
    // constant from a constant start, by one), or -1 when one is not known.
    // Sibling inner loops multiply too, which only overstates the work, and
    // the product stops growing at PP_MIN_TRIP.
    final i64 ppInnerTrips(Array* body, IRBlock* H, Map* defOf)
        {
        i64 work = (i64)1;
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            IRBlock* ib = (IRBlock*)body.get(b);
            if (ib == H || ib.phis().count() == (u32)0)
                continue;
            IRInsn* t = ib.term();
            if (t == (IRInsn*)0 || !t.isOp(opCondBranch) || t.ops().count() < 1)
                return (i64)-1;
            IROperand* c = (IROperand*)t.ops().get((u32)0);
            if (c.kind() != (u8)OPK_USE || c.val() == (IRValue*)0)
                return (i64)-1;
            IRInsn* cmp = (IRInsn*)defOf.get((Hashable*)c.val());
            if (cmp == (IRInsn*)0 || !cmp.isOp(opICmp) || cmp.ops().count() != 2)
                return (i64)-1;
            String* pr = cmp.pred();
            bool le = pr.equals(String.withCString("SLE")) || pr.equals(String.withCString("ULE"));
            if (!le && !pr.equals(String.withCString("SLT")) && !pr.equals(String.withCString("ULT")))
                return (i64)-1;
            IROperand* c0 = (IROperand*)cmp.ops().get((u32)0);
            i64 hi = (i64)0;
            if (c0.kind() != (u8)OPK_USE || !constValue(defOf, (IROperand*)cmp.ops().get((u32)1), &hi))
                return (i64)-1;
            // The counter: a phi of this block, a constant on one edge and
            // itself plus one on the other.
            IRInsn* ph = (IRInsn*)0;
            for (u32 i = (u32)0; i < ib.phis().count(); i = i + (u32)1)
                if (((IRInsn*)ib.phis().get(i)).res() == c0.val())
                    ph = (IRInsn*)ib.phis().get(i);
            if (ph == (IRInsn*)0 || ph.ops().count() != (u32)4)
                return (i64)-1;
            i64 lo = (i64)0;
            bool haveLo = false;
            bool stepOne = false;
            for (u32 q = (u32)1; q < (u32)4; q = q + (u32)2)
                {
                IROperand* o = (IROperand*)ph.ops().get(q);
                i64 k = (i64)0;
                if (constValue(defOf, o, &k))
                    {
                    lo = k;
                    haveLo = true;
                    continue;
                    }
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                    return (i64)-1;
                IRInsn* st = (IRInsn*)defOf.get((Hashable*)o.val());
                if (st == (IRInsn*)0 || !st.isOp(opAdd) || st.ops().count() != 2)
                    return (i64)-1;
                IROperand* s0 = (IROperand*)st.ops().get((u32)0);
                IROperand* s1 = (IROperand*)st.ops().get((u32)1);
                i64 one = (i64)0;
                if ((s0.kind() == (u8)OPK_USE && s0.val() == ph.res() && constValue(defOf, s1, &one) && one == (i64)1)
                    || (s1.kind() == (u8)OPK_USE && s1.val() == ph.res() && constValue(defOf, s0, &one) && one == (i64)1))
                    stepOne = true;
                }
            if (!haveLo || !stepOne)
                return (i64)-1;
            i64 trip = hi + (le ? (i64)1 : (i64)0) - lo;
            if (trip < (i64)0)
                trip = (i64)0;
            work = work * trip;
            if (work >= (i64)PP_MIN_TRIP)
                return (i64)PP_MIN_TRIP;
            }
        return work;
        }

    final bool ppOutlinePar(IRModule* m, IRFunc* fn, LRCLoop* L, IRInsn* at, IRBlock* E,
                      Array* liveIns, IRValue* memIn, IRValue* memLast, Array* liveOuts)
        {
        if (_profile == (OptProfile*)0 || !_profile.ptr64())
            return ppNo("this target has no par runtime for it");
        // The runtime in the program, or its declarations from libRuntime
        // (2026-11-03): a method of an imported class is a symbol with its
        // signature, not a function with a body; its return type is the
        // signature's.
        IRFunc* makeF = self.funcNamed(m, String.withCString("ParFnChunk$make"));
        IRSymbol* baseVt = self.symNamed(m, String.withCString("ParFnChunk$vtbl"));
        String* makeRet = makeF != (IRFunc*)0 ? makeF.ret() : ppSigRet(self.symNamed(m, String.withCString("ParFnChunk$make")));
        if (makeRet == (String*)0)
            return ppNo("no ParFnChunk.make");
        if (funcNamed(m, String.withCString("ParFnChunk$runOn")) == (IRFunc*)0
            && symNamed(m, String.withCString("ParFnChunk$runOn")) == (IRSymbol*)0)
            return ppNo("no ParFnChunk.runOn");
        if (funcNamed(m, String.withCString("ParFnChunk$ctx")) == (IRFunc*)0
            && symNamed(m, String.withCString("ParFnChunk$ctx")) == (IRSymbol*)0)
            return ppNo("no ParFnChunk.ctx");
        if (baseVt == (IRSymbol*)0 || baseVt.slots() == 0)
            return ppNo("no ParFnChunk vtable");
        // The three per-block methods are in the vtable (ParFnChunkBase).
        u32 have = (u32)0;
        for (u32 k = (u32)0; k < baseVt.slots().count(); k = k + (u32)1)
            {
            String* s = (String*)baseVt.slots().get(k);
            if (s.equals(String.withCString("ParFnChunk$body")) || s.equals(String.withCString("ParFnChunk$resetCtx"))
                || s.equals(String.withCString("ParFnChunk$mergeCtx")))
                have = have + (u32)1;
            }
        if (have != (u32)3)
            return ppNo("ParFnChunk's vtable lacks body, resetCtx or mergeCtx");
        IRBlock* P = L.pre();
        IRBlock* H = L.header();
        Array* body = L.body();
        Map* defOf = self.defMapAll(fn);
        Map* defBlk = self.defBlockMap(fn);
        // The exit test.
        IRInsn* t = H.term();
        if (t == (IRInsn*)0 || !t.isOp(opCondBranch) || t.ops().count() < 3)
            return ppNo("its exit test is not a compare and branch");
        IROperand* onTrue = (IROperand*)t.ops().get((u32)1);
        IROperand* onFalse = (IROperand*)t.ops().get((u32)2);
        if (onTrue.kind() != (u8)OPK_BLOCK || !self.hasBlock(body, onTrue.blk())
            || onFalse.kind() != (u8)OPK_BLOCK || onFalse.blk() != E)
            return ppNo("it can leave other than at its exit test");
        IRInsn* cmp = (IRInsn*)defOf.get((Hashable*)((IROperand*)t.ops().get((u32)0)).val());
        if (cmp == (IRInsn*)0 || !cmp.isOp(opICmp) || cmp.ops().count() != 2)
            return ppNo("its exit test is not an integer compare");
        String* pred = cmp.pred();
        bool le = pred.equals(String.withCString("SLE")) || pred.equals(String.withCString("ULE"));
        if (!le && !pred.equals(String.withCString("SLT")) && !pred.equals(String.withCString("ULT")))
            return ppNo("its exit test is not < or <=");
        IROperand* c0 = (IROperand*)cmp.ops().get((u32)0);
        IROperand* c1 = (IROperand*)cmp.ops().get((u32)1);
        if (c0.kind() != (u8)OPK_USE || c1.kind() != (u8)OPK_USE)
            return ppNo("its exit test does not compare two values");
        // The induction variable and the accumulators.
        IRInsn* iv = (IRInsn*)0;
        Array* reds = new Array();      // the accumulator phis
        Array* redOps = new Array();    // String@: Add, FAdd, Mul, FMul, Xor, Or, And, or Min:/Max: S, U or F
        for (u32 i = (u32)0; i < H.phis().count(); i = i + (u32)1)
            {
            IRInsn* phi = (IRInsn*)H.phis().get(i);
            if (phi.res() == (IRValue*)0 || ppIsMem(phi.res()))
                continue;
            if (phi.ops().count() != (u32)4)
                return ppNo("a value carried round it comes in from more than one place");
            IRValue* nx = ppPhiIn(phi, L, true);
            IRInsn* step = nx != (IRValue*)0 ? (IRInsn*)defOf.get((Hashable*)nx) : (IRInsn*)0;
            // A running minimum or maximum, if-converted to a Select.
            String* mm = step != (IRInsn*)0 ? ppMinMaxOf(step, phi.res(), defOf) : (String*)0;
            if (mm != (String*)0)
                {
                reds.add((Object*)phi);
                redOps.add((Object*)mm);
                continue;
                }
            // A conditional update, `if (c) acc = acc op x` if-converted to
            // Select(c, acc op x, acc): each chunk folds its own, from the
            // identity, and the partials fold as any of op's.
            String* co = step != (IRInsn*)0 ? ppCondUpdateOf(step, phi.res(), defOf) : (String*)0;
            if (co != (String*)0)
                {
                reds.add((Object*)phi);
                redOps.add((Object*)co);
                continue;
                }
            // Carried through an inner loop (`for i: for j: t += x`): the next
            // value is the inner header's phi, which starts from this one and
            // steps by an operator a reduction may use.
            String* nest = step != (IRInsn*)0 ? ppNestedRedOf(fn, L, step, phi.res(), defOf) : (String*)0;
            if (nest != (String*)0)
                {
                reds.add((Object*)phi);
                redOps.add((Object*)nest);
                continue;
                }
            if (step == (IRInsn*)0 || step.ops().count() != (u32)2)
                return ppNo("a value carried round it is not one step of the loop");
            bool addI = step.isOp(opAdd);
            if (!addI && !ppRedOp(step.opc()))
                return ppNo("a value carried round it is neither a counter nor a reduction");
            IROperand* s0 = (IROperand*)step.ops().get((u32)0);
            IROperand* s1 = (IROperand*)step.ops().get((u32)1);
            IROperand* other = (IROperand*)0;
            if (s0.kind() == (u8)OPK_USE && s0.val() == phi.res())
                other = s1;
            else if (s1.kind() == (u8)OPK_USE && s1.val() == phi.res())
                other = s0;
            // A tree of the one operator, the accumulator once among its
            // leaves (`t = t + x1 + x2 + x3`): a reduction by it.
            if (other == (IROperand*)0 && ppAssocChainOf(step, phi.res(), defOf))
                {
                reds.add((Object*)phi);
                redOps.add((Object*)step.op());
                continue;
                }
            if (other == (IROperand*)0)
                return ppNo("a value carried round it does not change");
            if (iv == (IRInsn*)0 && addI && c0.val() == phi.res() && ppConstOne(other, defOf))
                {
                iv = phi;
                continue;
                }
            if (other.kind() == (u8)OPK_USE && ppDependsOn(other.val(), phi.res(), defOf, (u32)0))
                return ppNo("a reduction depends on itself other than through its step");
            reds.add((Object*)phi);
            redOps.add((Object*)step.op());
            }
        if (iv == (IRInsn*)0 || !ppIntType(iv.res().ty()))
            return ppNo("it has no integer counter");
        // An accumulator is folded per chunk and combined at the end, so the
        // loop may only update it: a running value read inside the loop (a
        // prefix sum, `s += a[i]; b[i] = s`) depends on every earlier item and
        // is no reduction. Lifted, each chunk started from the identity and
        // b came out wrong in every mode.
        // A running total (#272) is the exception: the accumulator stored at
        // every element of arrays the loop uses for nothing else. It runs in
        // two passes (ParFnChunk.runScanOn), alone (no other accumulator).
        _ppScanSt = (Array*)0;
        _ppScanAt = (Array*)0;
        for (u32 r = (u32)0; r < reds.count(); r = r + (u32)1)
            if (ppAccReadInLoop(L, (IRInsn*)reds.get(r), defOf))
                {
                if (reds.count() == (u32)1 && ppScanOk(L, (IRInsn*)reds.get(r), (String*)redOps.get(r), iv, defOf))
                    continue;
                return ppNo("an accumulator read in the loop (a running value, not a reduction)");
                }
        // The bound is from outside the loop, or constants the loop recomputes
        // (a `#define` bound, widened in the header), which the call site
        // computes again.
        IRValue* bound = c1.val();
        IRBlock* bb = (IRBlock*)defBlk.get((Hashable*)bound);
        bool remat = bb != (IRBlock*)0 && self.hasBlock(body, bb);
        bool rematLoads = false;
        if (remat && !ppConstChain(bound, defOf, (u32)0))
            {
            // A bound loaded in the loop from addresses it does not move:
            // read once at the call site, the loads guarded (ppOverlapGuard).
            Array* bl = new Array();
            if (!self.ppLoadBound(bound, L, defOf, defBlk, (u32)0, bl))
                return ppNo("its bound is read from memory the loop may change");
            rematLoads = true;
            }
        // An innermost loop of a few items known here (a 3x3 stencil's row) is no block:
        // a block costs a launch, which a GPU pays per run of the outer loop.
        IRValue* start = ppPhiIn(iv, L, false);
        i64 klo = (i64)0;
        i64 khi = (i64)0;
        // Innermost only: a short loop around inner loops (gemm's rows) is
        // work enough. An inner loop shows as phis in a block past the header.
        bool innermost = true;
        for (u32 b = (u32)0; b < body.count() && innermost; b = b + (u32)1)
            if ((IRBlock*)body.get(b) != H && ((IRBlock*)body.get(b)).phis().count() > (u32)0)
                innermost = false;
        // A nest of such loops (a 3x3 stencil: dy around dx) is judged by its
        // whole work: the product of the trips, when every inner loop's is
        // known too. An inner trip not known here (gemm's columns) leaves the
        // nest a block.
        if (start != (IRValue*)0 && constValue(defOf, IROperand.useVal(start), &klo) && constValue(defOf, c1, &khi))
            {
            i64 work = khi + (le ? (i64)1 : (i64)0) - klo;
            if (!innermost)
                {
                i64 inner = ppInnerTrips(body, H, defOf);
                work = inner < (i64)0 ? (i64)PP_MIN_TRIP : work * inner;
                }
            if (work < (i64)PP_MIN_TRIP)
                {
                _ppStayPut = true;
                return ppNo("a constant trip below PP_MIN_TRIP items");
                }
            }
        // Only accumulators are read after the loop.
        for (u32 i = (u32)0; i < liveOuts.count(); i = i + (u32)1)
            {
            bool isRed = false;
            for (u32 r = (u32)0; r < reds.count() && !isRed; r = r + (u32)1)
                isRed = ((IRInsn*)reds.get(r)).res() == (IRValue*)liveOuts.get(i);
            if (!isRed)
                return ppNo("a value it leaves for the code after it is not a reduction");
            }
        // The memory: stores to [i] only, a stored array read only at [i].
        // Its own reason, already given (ppNo).
        if (!ppParMemoryOk(fn, L, iv.res(), defOf, defBlk))
            return false;

        // An array reduction calls the runtime's arrNew and arrMerge.
        u32 nHist = _ppHistSt.count();
        if (_ppScanSt != (Array*)0 && nHist > (u32)0)
            return ppNo("a running total beside an array reduction");
        if (_ppScanSt != (Array*)0
            && ((funcNamed(m, String.withCString("ParFnChunk$runScanOn")) == (IRFunc*)0
                 && symNamed(m, String.withCString("ParFnChunk$runScanOn")) == (IRSymbol*)0)
                || (funcNamed(m, String.withCString("ParFnChunk$fixRange")) == (IRFunc*)0
                    && symNamed(m, String.withCString("ParFnChunk$fixRange")) == (IRSymbol*)0)))
            return ppNo("the runtime has no ParFnChunk.runScanOn");
        if (nHist > (u32)0
            && ((funcNamed(m, String.withCString("ParFnChunk$arrNew")) == (IRFunc*)0
                 && symNamed(m, String.withCString("ParFnChunk$arrNew")) == (IRSymbol*)0)
                || (funcNamed(m, String.withCString("ParFnChunk$arrMerge")) == (IRFunc*)0
                    && symNamed(m, String.withCString("ParFnChunk$arrMerge")) == (IRSymbol*)0)))
            return ppNo("no ParFnChunk.arrNew or arrMerge");
        bool mmHist = false;
        for (u32 h = (u32)0; h < nHist; h = h + (u32)1)
            mmHist = mmHist || ((((Number*)_ppHistCode.get(h)).asI64() >> (i64)4) & (i64)15) >= (i64)5;
        if (mmHist && funcNamed(m, String.withCString("ParFnChunk$arrNewFor")) == (IRFunc*)0
            && symNamed(m, String.withCString("ParFnChunk$arrNewFor")) == (IRSymbol*)0)
            return ppNo("no ParFnChunk.arrNewFor");
        // The captures: the live-ins the body reads, less those only the
        // counter's start and the exit test read (lo and hi stand for them).
        Array* ins = new Array();
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)liveIns.get(i);
            bool used = false;
            for (u32 bb2 = (u32)0; bb2 < body.count() && !used; bb2 = bb2 + (u32)1)
                {
                Array* all = ppAllInsns((IRBlock*)body.get(bb2));
                for (u32 q = (u32)0; q < all.count() && !used; q = q + (u32)1)
                    {
                    IRInsn* n = (IRInsn*)all.get(q);
                    for (u32 k = (u32)0; k < n.ops().count() && !used; k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)n.ops().get(k);
                        if (o.kind() != (u8)OPK_USE || o.val() != v)
                            continue;
                        if (n == cmp && k == (u32)1)
                            continue;
                        // The counter's start and an accumulator's: lo, and
                        // the accumulator's own slot, carry them.
                        if ((n == iv || reds.indexOf((Object*)n) != (u32)$FFFFFFFF) && k > (u32)0
                            && ((IROperand*)n.ops().get(k - (u32)1)).kind() == (u8)OPK_BLOCK
                            && ((IROperand*)n.ops().get(k - (u32)1)).blk() == P)
                            continue;
                        used = true;
                        }
                    }
                }
            if (used)
                ins.add((Object*)v);
            }
        liveIns = ins;
        // A load from an address the loop does not move (a std::vector's
        // begin) is made once at the call site and is a capture of its own;
        // a live-in only such loads read (the vector) is no capture.
        Array* hoistAt = new Array();   // Number@: the capture each of _ppInvLoads becomes
        // The arithmetic in the loop that only those loads' addresses use
        // (a field's address): made again at the call site, not in the block.
        Set* hoistOnly = new Set();
        Array* cand = new Array();
        for (u32 q = (u32)0; q < _ppInvLoads.count(); q = q + (u32)1)
            self.ppAddrChain(((IROperand*)((IRInsn*)_ppInvLoads.get(q)).ops().get((u32)0)).val(), L, defOf, defBlk, cand, (u32)0);
        // And the bound's arithmetic (the vector's end less its begin), for
        // which the block's exit test reads the chunk's end.
        if (rematLoads)
            self.ppAddrChain(bound, L, defOf, defBlk, cand, (u32)0);
        for (u32 q = (u32)0; q < cand.count(); q = q + (u32)1)
            hoistOnly.add((Hashable*)cand.get(q));
        bool shrunk = true;
        while (shrunk)
            {
            shrunk = false;
            for (u32 bb2 = (u32)0; bb2 < body.count(); bb2 = bb2 + (u32)1)
                {
                Array* all = ppAllInsns((IRBlock*)body.get(bb2));
                for (u32 q = (u32)0; q < all.count(); q = q + (u32)1)
                    {
                    IRInsn* n = (IRInsn*)all.get(q);
                    if (_ppInvLoads.indexOf((Object*)n) != (u32)$FFFFFFFF
                        || (n.res() != (IRValue*)0 && hoistOnly.contains((Hashable*)n.res())))
                        continue;
                    for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)n.ops().get(k);
                        if (n == cmp && k == (u32)1)
                            continue;
                        if (o.kind() == (u8)OPK_USE && hoistOnly.contains((Hashable*)o.val()))
                            {
                            hoistOnly.remove((Hashable*)o.val());
                            shrunk = true;
                            }
                        }
                    }
                }
            }
        ins = new Array();
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)liveIns.get(i);
            bool other = _ppInvLoads.count() == (u32)0;
            for (u32 bb2 = (u32)0; bb2 < body.count() && !other; bb2 = bb2 + (u32)1)
                {
                Array* all = ppAllInsns((IRBlock*)body.get(bb2));
                for (u32 q = (u32)0; q < all.count() && !other; q = q + (u32)1)
                    {
                    IRInsn* n = (IRInsn*)all.get(q);
                    if (_ppInvLoads.indexOf((Object*)n) != (u32)$FFFFFFFF
                        || (n.res() != (IRValue*)0 && hoistOnly.contains((Hashable*)n.res())))
                        continue;
                    for (u32 k = (u32)0; k < n.ops().count() && !other; k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)n.ops().get(k);
                        if (o.kind() == (u8)OPK_USE && o.val() == v)
                            other = true;
                        }
                    }
                }
            if (other)
                ins.add((Object*)v);
            }
        liveIns = ins;
        for (u32 q = (u32)0; q < _ppInvLoads.count(); q = q + (u32)1)
            {
            // A second load of one address is the first's capture.
            IRValue* first = (IRValue*)_ppInvSame.get((Hashable*)((IRInsn*)_ppInvLoads.get(q)).res());
            u32 fq = (u32)$FFFFFFFF;
            for (u32 e = (u32)0; first != (IRValue*)0 && e < q && fq == (u32)$FFFFFFFF; e = e + (u32)1)
                if (((IRInsn*)_ppInvLoads.get(e)).res() == first)
                    fq = e;
            if (fq != (u32)$FFFFFFFF)
                {
                hoistAt.add(hoistAt.get(fq));
                continue;
                }
            hoistAt.add((Object*)Number.with(liveIns.count()));
            liveIns.add((Object*)((IRInsn*)_ppInvLoads.get(q)).res());
            }
        // A running total's arrays: their capture positions (the record's
        // fields), found before anything is changed. Positions stay through
        // the casts below.
        if (_ppScanSt != (Array*)0)
            {
            _ppScanAt = new Array();
            for (u32 q = (u32)0; q < _ppScanSt.count(); q = q + (u32)1)
                {
                IRValue* bv = ppScanBase((IRInsn*)_ppScanSt.get(q), defOf);
                u32 at = bv != (IRValue*)0 ? liveIns.indexOf((Object*)bv) : (u32)$FFFFFFFF;
                if (at == (u32)$FFFFFFFF)
                    return ppNo("a running total's array is not one the block captures");
                _ppScanAt.add((Object*)Number.with(at));
                }
            }
        // An array reduction's array is reached through the chunk's private
        // copy: an AddrOf of it in the loop is not made in the block.
        for (u32 h = (u32)0; h < nHist; h = h + (u32)1)
            hoistOnly.add((Hashable*)_ppHistBase.get(h));
        // Which captures the loop only reads (before the casts below replace
        // untyped ones in place: the positions stay).
        ppReadOnlyCaptures(liveIns, defOf);
        // And which it writes whole over its range, never reading: their old
        // contents need not reach a GPU.
        ppWrittenWholeCaptures(L, liveIns, iv.res(), defOf);
        // An untyped pointer (the C path's `ptr`) that the loop only ever
        // casts to one element type is captured as that type, cast once at
        // the call: a kernel cannot cast a device pointer, and the loop then
        // reads it as a typed pointer, as xc's own do.
        Map* castTo = new Map();       // a cast's result in the loop -> the live-in index it stands for
        // The hoisted loads, made in the preheader in order: their results in
        // the loop stand for their captures, as a cast's does.
        _ppHoisted = new Map();
        IRValue* hoistMem = memIn;
        Array* hoistAddr = new Array();
        for (u32 q = (u32)0; q < _ppInvLoads.count(); q = q + (u32)1)
            {
            IRInsn* n = (IRInsn*)_ppInvLoads.get(q);
            u32 ci = ((Number*)hoistAt.get(q)).asU32();
            IRValue* first = (IRValue*)_ppInvSame.get((Hashable*)n.res());
            if (first != (IRValue*)0 && _ppHoisted.get((Hashable*)first) != (Object*)0)
                {
                _ppHoisted.set((Hashable*)n.res(), _ppHoisted.get((Hashable*)first));
                castTo.set((Hashable*)n.res(), (Object*)Number.with(ci));
                continue;
                }
            IRInsn* c = IRInsn.with(String.withCString("Load"));
            IRValue* r = new IRValue(n.res().ty());
            c.setRes(r);
            IRValue* ha = self.ppRematMem(P, ((IROperand*)n.ops().get((u32)0)).val(), defOf, defBlk, L);
            hoistAddr.add((Object*)ha);
            c.add(IROperand.useVal(ha));
            c.add(IROperand.useVal(hoistMem));
            hoistMem = new IRValue(String.withCString("Mem"));
            c.setMemRes(hoistMem);
            P.add(c);
            _ppHoisted.set((Hashable*)n.res(), (Object*)r);
            liveIns.set(ci, (Object*)r);
            castTo.set((Hashable*)n.res(), (Object*)Number.with(ci));
            }
        for (u32 i = (u32)0; i < liveIns.count(); i = i + (u32)1)
            {
            IRValue* v = (IRValue*)liveIns.get(i);
            if (!v.ty().equals(String.withCString("Ptr(U8, unbanked)")))
                continue;
            // A hoisted load's casts are of its result in the loop (of each
            // load of its address).
            Array* inLoop = new Array();
            for (u32 q = (u32)0; q < hoistAt.count(); q = q + (u32)1)
                if (((Number*)hoistAt.get(q)).asU32() == i)
                    inLoop.add((Object*)((IRInsn*)_ppInvLoads.get(q)).res());
            if (inLoop.count() == (u32)0)
                inLoop.add((Object*)v);
            String* tt = (String*)0;
            bool ok = true;
            Array* casts = new Array();
            for (u32 bb2 = (u32)0; bb2 < body.count() && ok; bb2 = bb2 + (u32)1)
                {
                Array* all = ppAllInsns((IRBlock*)body.get(bb2));
                for (u32 q = (u32)0; q < all.count() && ok; q = q + (u32)1)
                    {
                    IRInsn* n = (IRInsn*)all.get(q);
                    for (u32 k = (u32)0; k < n.ops().count() && ok; k = k + (u32)1)
                        {
                        IROperand* o = (IROperand*)n.ops().get(k);
                        if (o.kind() != (u8)OPK_USE || inLoop.indexOf((Object*)o.val()) == (u32)$FFFFFFFF)
                            continue;
                        if (n.res() != (IRValue*)0 && hoistOnly.contains((Hashable*)n.res()))
                            continue;
                        if (!n.isOp(opBitcast) || n.res() == (IRValue*)0
                            || !IRType.isPtr(n.res().ty()))
                            ok = false;
                        else if (tt == (String*)0)
                            tt = n.res().ty();
                        else if (!tt.equals(n.res().ty()))
                            ok = false;
                        if (ok)
                            casts.add((Object*)n);
                        }
                    }
                }
            if (!ok || tt == (String*)0)
                continue;
            IRValue* vt = ppEmit(P, String.withCString("Bitcast"), tt, IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
            liveIns.set(i, (Object*)vt);
            for (u32 c = (u32)0; c < casts.count(); c = c + (u32)1)
                castTo.set((Hashable*)((IRInsn*)casts.get(c)).res(), (Object*)Number.with(i));
            }
        // ── the record: ParChunk's prefix (a word, lo, hi), then the live-ins,
        // then the accumulators, 8 bytes each. A struct of its own, read
        // with FieldAddr, so that the loop's function has the shape of a
        // generated block's run(): what the kernel printers read.
        u32 nIn = liveIns.count();
        u32 bytes = (u32)24 + (nIn + reds.count() + nHist) * (u32)8;
        u32 histAt = (u32)3 + nIn + reds.count();   // the first private copy's field
        IRLayout* recL = IRLayout.with(bytes, (u32)8);
        recL.addField((u32)0, String.withCString("Ptr(Void, unbanked)"));
        recL.addField((u32)8, String.withCString("I64"));
        recL.addField((u32)16, String.withCString("I64"));
        for (u32 i = (u32)0; i < nIn; i = i + (u32)1)
            recL.addField((u32)24 + i * (u32)8, ((IRValue*)liveIns.get(i)).ty());
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            recL.addField((u32)24 + (nIn + i) * (u32)8, ((IRInsn*)reds.get(i)).res().ty());
        for (u32 h = (u32)0; h < nHist; h = h + (u32)1)
            recL.addField((histAt + h) * (u32)8, ((IRValue*)_ppHistBase.get(h)).ty());
        String* recT = String.withFormat("Ptr(Agg(%u), unbanked)", m.addLayout(recL));
        _ppOutN = _ppOutN + (u32)1;
        String* stem = String.withFormat("ParOut$%u%s", _ppOutN, optModTag().cString());
        String* objT = makeRet;
        String* u8p = String.withCString("Ptr(U8, unbanked)");
        String* ivT = iv.res().ty();

        // ── run(rec): the loop over [rec.lo, rec.hi) ──
        IRFunc* B = new IRFunc();
        // ParImpl$o<n>$run: the name the kernel printers find a block by, and
        // the mark the kernel passes know it by.
        String* pcls = String.withFormat("ParImpl$o%u%s", _ppOutN, optModTag().cString());
        B.setName(String.withFormat("%s$run", pcls.cString()));
        B.setParKernel((u8)PARK_OUTLINED);
        if (fn.hasDbg())
            B.setDbg(fn.dbgFile(), fn.dbgLine(), fn.dbgCol());
        IRValue* bRec = new IRValue(recT);
        IRValue* bMem = new IRValue(String.withCString("Mem"));
        B.addParam(bRec);
        B.addParam(bMem);
        IRBlock* entry = new IRBlock(String.withCString("bb_entry"));
        Map* remap = new Map();
        IRValue* mcur = bMem;
        // hi, then the captures and accumulators, then lo, each narrowed as
        // it is read: the order a generated block's run reads them in.
        IRValue* bHi = ppFieldLoad(entry, bRec, (u32)2, String.withCString("I64"), mcur);
        mcur = _ppLastMem;
        IRValue* hiT = ppConvertTo(entry, bHi, ivT);
        // The chunk's end is never past the loop's own bound, so where that
        // bound is a constant N below 2^31 and the test unsigned, the end is
        // clamped to it: free at run time, and it proves the iv inside
        // [0, N), so `a[zext i]` narrows to the iv-indexed form the escape-time
        // vectoriser takes (bounds-elide's wide-index narrowing). C nbody's
        // outlined block stayed scalar without it: 95 ms on one thread
        // against the plain build's 6.0 (2026-10-25).
        i32 boundN = (i32)0;
        bool unsignedTest = pred.equals(String.withCString("ULT")) || pred.equals(String.withCString("ULE"));
        if (unsignedTest && (IRType.is(ivT, tyI32) || IRType.is(ivT, tyU32))
            && self.vecConst((IROperand*)cmp.ops().get((u32)1), defOf, &boundN) && boundN > (i32)0
            && (le ? boundN < (i32)$7FFFFFFF : true))
            {
            i32 cap = le ? boundN + (i32)1 : boundN;
            IRInsn* lt = IRInsn.with(String.withCString("ICmp"));
            lt.setRes(new IRValue(String.withCString("Bool")));
            lt.setPred(String.withCString("ULT"));
            lt.add(IROperand.useVal(hiT));
            lt.add(IROperand.immI((i64)cap, ivT));
            entry.add(lt);
            IRInsn* sel = IRInsn.with(String.withCString("Select"));
            sel.setRes(new IRValue(ivT));
            sel.add(IROperand.useVal(lt.res()));
            sel.add(IROperand.useVal(hiT));
            sel.add(IROperand.immI((i64)cap, ivT));
            entry.add(sel);
            hiT = sel.res();
            }
        for (u32 i = (u32)0; i < nIn; i = i + (u32)1)
            {
            IRValue* v = (IRValue*)liveIns.get(i);
            IRValue* ld = ppFieldLoad(entry, bRec, (u32)3 + i, v.ty(), mcur);
            mcur = _ppLastMem;
            remap.set((Hashable*)v, (Object*)IROperand.useVal(ld));
            }
        // The casts the typed captures stand for read the capture.
        Array* castKeys = castTo.allKeys();
        for (u32 c = (u32)0; c < castKeys.count(); c = c + (u32)1)
            {
            IRValue* cr = (IRValue*)castKeys.get(c);
            u32 li = ((Number*)castTo.get((Hashable*)cr)).asU32();
            remap.set((Hashable*)cr, remap.get((Hashable*)liveIns.get(li)));
            }
        Array* redInit = new Array();
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            {
            IRInsn* r = (IRInsn*)reds.get(i);
            redInit.add((Object*)ppFieldLoad(entry, bRec, (u32)3 + nIn + i, r.res().ty(), mcur));
            mcur = _ppLastMem;
            }
        for (u32 h = (u32)0; h < nHist; h = h + (u32)1)
            {
            IRValue* hb = (IRValue*)_ppHistBase.get(h);
            IRValue* pv = ppFieldLoad(entry, bRec, histAt + h, hb.ty(), mcur);
            mcur = _ppLastMem;
            remap.set((Hashable*)hb, (Object*)IROperand.useVal(pv));
            }
        IRValue* bLo = ppFieldLoad(entry, bRec, (u32)1, String.withCString("I64"), mcur);
        mcur = _ppLastMem;
        remap.set((Hashable*)memIn, (Object*)IROperand.useVal(mcur));
        IRValue* loT = ppConvertTo(entry, bLo, ivT);
        Map* blockMap = new Map();
        IRBlock* exitB = new IRBlock(String.withCString("bb_out_exit"));
        blockMap.set((Hashable*)E, (Object*)exitB);
        Array* ordered = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)fn.blocks().get(b);
            if (!self.hasBlock(body, ob))
                continue;
            ordered.add((Object*)ob);
            blockMap.set((Hashable*)ob, (Object*)new IRBlock(ob.name()));
            Array* all = ppAllInsns(ob);
            for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)all.get(i);
                if (n.res() != (IRValue*)0 && (castTo.get((Hashable*)n.res()) != (Object*)0 || hoistOnly.contains((Hashable*)n.res())))
                    continue;
                if (n.res() != (IRValue*)0)
                    remap.set((Hashable*)n.res(), (Object*)IROperand.useVal(new IRValue(n.res().ty())));
                if (n.memRes() != (IRValue*)0)
                    remap.set((Hashable*)n.memRes(), (Object*)IROperand.useVal(new IRValue(n.memRes().ty())));
                }
            }
        // A hoisted load is not in the block: its memory token is the one
        // it read.
        for (u32 q = (u32)0; q < _ppInvLoads.count(); q = q + (u32)1)
            {
            IRInsn* n = (IRInsn*)_ppInvLoads.get(q);
            if (n.memRes() != (IRValue*)0 && n.ops().count() > (u32)1
                && ((IROperand*)n.ops().get((u32)1)).kind() == (u8)OPK_USE)
                remap.set((Hashable*)n.memRes(), (Object*)IROperand.useVal(self.remappedValue(remap, ((IROperand*)n.ops().get((u32)1)).val())));
            }
        IRInsn* br = IRInsn.with(String.withCString("Branch"));
        br.add(IROperand.block((IRBlock*)blockMap.get((Hashable*)H)));
        entry.setTerm(br);
        B.addBlock(entry);
        for (u32 b = (u32)0; b < ordered.count(); b = b + (u32)1)
            {
            IRBlock* ob = (IRBlock*)ordered.get(b);
            IRBlock* nb = (IRBlock*)blockMap.get((Hashable*)ob);
            for (u32 i = (u32)0; i < ob.phis().count(); i = i + (u32)1)
                {
                IRInsn* phi = (IRInsn*)ob.phis().get(i);
                IRInsn* c = self.cloneInsn(remap, blockMap, phi);
                // The edge from the preheader: from the entry, with the chunk's
                // start for the induction variable and the record's value for
                // an accumulator.
                IRValue* first = (IRValue*)0;
                if (phi == iv)
                    first = loT;
                else if (reds.indexOf((Object*)phi) != (u32)$FFFFFFFF)
                    first = (IRValue*)redInit.get(reds.indexOf((Object*)phi));
                for (u32 k = (u32)0; k + (u32)1 < c.ops().count(); k = k + (u32)2)
                    {
                    IROperand* o = (IROperand*)c.ops().get(k);
                    if (o.kind() == (u8)OPK_BLOCK && o.blk() == P)
                        {
                        c.ops().set(k, (Object*)IROperand.block(entry));
                        if (first != (IRValue*)0)
                            c.ops().set(k + (u32)1, (Object*)IROperand.useVal(first));
                        }
                    }
                nb.addPhi(c);
                }
            for (u32 i = (u32)0; i < ob.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)ob.insns().get(i);
                if (n.res() != (IRValue*)0 && (castTo.get((Hashable*)n.res()) != (Object*)0 || hoistOnly.contains((Hashable*)n.res())))
                    continue;
                IRInsn* c = self.cloneInsn(remap, blockMap, n);
                // The exit test against the chunk's end, always `<`.
                if (n == cmp)
                    {
                    c.ops().set((u32)1, (Object*)IROperand.useVal(hiT));
                    if (le)
                        c.setPred(pred.equals(String.withCString("SLE")) ? String.withCString("SLT") : String.withCString("ULT"));
                    }
                nb.add(c);
                }
            nb.setTerm(self.cloneInsn(remap, blockMap, ob.term()));
            B.addBlock(nb);
            }
        // At the exit, the accumulators back into the record.
        IRValue* mx = memLast != (IRValue*)0 ? self.remappedValue(remap, memLast) : mcur;
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            {
            IRInsn* r = (IRInsn*)reds.get(i);
            mx = ppFieldStore(exitB, bRec, (u32)3 + nIn + i, self.remappedValue(remap, r.res()), mx);
            }
        IRInsn* ret = IRInsn.with(String.withCString("Return"));
        ret.add(IROperand.useVal(mx));
        exitB.setTerm(ret);
        B.addBlock(exitB);

        // ── body(self, ctx, lo, hi): the chunk's range into its record, and run ──
        IRFunc* W = new IRFunc();
        W.setName(String.withFormat("%s$body", stem.cString()));
        IRValue* wSelf = new IRValue(objT);
        IRValue* wCtx = new IRValue(u8p);
        IRValue* wLo = new IRValue(String.withCString("I64"));
        IRValue* wHi = new IRValue(String.withCString("I64"));
        IRValue* wMem = new IRValue(String.withCString("Mem"));
        W.addParam(wSelf);
        W.addParam(wCtx);
        W.addParam(wLo);
        W.addParam(wHi);
        W.addParam(wMem);
        IRBlock* wb = new IRBlock(String.withCString("bb_entry"));
        IRValue* wRec = ppEmit(wb, String.withCString("Bitcast"), recT, IROperand.useVal(wCtx), (IROperand*)0, (IROperand*)0);
        IRValue* wm = ppFieldStore(wb, wRec, (u32)1, wLo, wMem);
        wm = ppFieldStore(wb, wRec, (u32)2, wHi, wm);
        IRInsn* wc = IRInsn.with(String.withCString("Call"));
        wc.setCc(String.withCString("CallConv::Standard"));
        wc.add(IROperand.sym(B.name()));
        wc.add(IROperand.useVal(wRec));
        wc.add(IROperand.useVal(wm));
        wm = new IRValue(String.withCString("Mem"));
        wc.setMemRes(wm);
        wb.add(wc);
        IRInsn* wr = IRInsn.with(String.withCString("Return"));
        wr.add(IROperand.useVal(wm));
        wb.setTerm(wr);
        W.addBlock(wb);

        // ── resetCtx(self, ctx) and mergeCtx(self, into, from) ──
        IRFunc* R = new IRFunc();
        R.setName(String.withFormat("%s$resetCtx", stem.cString()));
        IRValue* rSelf = new IRValue(objT);
        IRValue* rCtx = new IRValue(u8p);
        IRValue* rMem = new IRValue(String.withCString("Mem"));
        R.addParam(rSelf);
        R.addParam(rCtx);
        R.addParam(rMem);
        IRBlock* rb = new IRBlock(String.withCString("bb_entry"));
        IRValue* rm = rMem;
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            {
            String* ty = ((IRInsn*)reds.get(i)).res().ty();
            IRValue* z = ppIdentity(rb, ty, (String*)redOps.get(i));
            rm = ppCtxStore(rb, rCtx, (u32)24 + (nIn + i) * (u32)8, z, rm);
            }
        for (u32 h = (u32)0; h < nHist; h = h + (u32)1)
            {
            i64 code = ((Number*)_ppHistCode.get(h)).asI64();
            u32 fill = ((code >> (i64)4) & (i64)15) == (i64)3 ? (u32)255 : (u32)0;
            IRValue* nbv = ppEmit(rb, String.withCString("Const"), String.withCString("I64"), IROperand.immI(code >> (i64)8, String.withCString("I64")), (IROperand*)0, (IROperand*)0);
            IRValue* fv = ppEmit(rb, String.withCString("Const"), String.withCString("U32"), IROperand.immI((i64)fill, String.withCString("U32")), (IROperand*)0, (IROperand*)0);
            // A min or max's copy starts from its identity, which only
            // arrNewFor knows (a signed one is not one byte repeated).
            IRValue* pv = (IRValue*)0;
            if (((code >> (i64)4) & (i64)15) >= (i64)5)
                {
                IRValue* cv = ppEmit(rb, String.withCString("Const"), String.withCString("I64"), IROperand.immI(code, String.withCString("I64")), (IROperand*)0, (IROperand*)0);
                pv = ppCall(rb, String.withCString("ParFnChunk$arrNewFor"), u8p, IROperand.useVal(cv), (IROperand*)0, (IROperand*)0, rm);
                }
            else
                pv = ppCall(rb, String.withCString("ParFnChunk$arrNew"), u8p, IROperand.useVal(nbv), IROperand.useVal(fv), (IROperand*)0, rm);
            rm = ppCtxStore(rb, rCtx, (histAt + h) * (u32)8, pv, _ppLastMem);
            }
        IRInsn* rr = IRInsn.with(String.withCString("Return"));
        rr.add(IROperand.useVal(rm));
        rb.setTerm(rr);
        R.addBlock(rb);
        IRFunc* G = new IRFunc();
        G.setName(String.withFormat("%s$mergeCtx", stem.cString()));
        IRValue* gSelf = new IRValue(objT);
        IRValue* gInto = new IRValue(u8p);
        IRValue* gFrom = new IRValue(u8p);
        IRValue* gMem = new IRValue(String.withCString("Mem"));
        G.addParam(gSelf);
        G.addParam(gInto);
        G.addParam(gFrom);
        G.addParam(gMem);
        IRBlock* gb = new IRBlock(String.withCString("bb_entry"));
        IRValue* gm = gMem;
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            {
            String* ty = ((IRInsn*)reds.get(i)).res().ty();
            u32 off = (u32)24 + (nIn + i) * (u32)8;
            IRValue* a = ppCtxLoad(gb, gInto, off, ty, gm);
            gm = _ppLastMem;
            IRValue* b2 = ppCtxLoad(gb, gFrom, off, ty, gm);
            gm = _ppLastMem;
            String* rop = (String*)redOps.get(i);
            IRValue* sum = (IRValue*)0;
            if (rop.hasPrefix(String.withCString("Min:")) || rop.hasPrefix(String.withCString("Max:")))
                {
                // The other's when it is smaller (min) or larger (max).
                bool isMax = rop.hasPrefix(String.withCString("Max:"));
                u8 kind = rop.byteAt((u32)4);
                IRInsn* c = IRInsn.with(String.withCString(kind == (u8)'F' ? "FCmp" : "ICmp"));
                IRValue* cv = new IRValue(String.withCString("Bool"));
                c.setRes(cv);
                c.setPred(String.withCString(kind == (u8)'F' ? (isMax ? "OGT" : "OLT")
                                             : kind == (u8)'U' ? (isMax ? "UGT" : "ULT")
                                             : (isMax ? "SGT" : "SLT")));
                c.add(IROperand.useVal(b2));
                c.add(IROperand.useVal(a));
                gb.add(c);
                sum = ppEmit(gb, String.withCString("Select"), ty, IROperand.useVal(cv), IROperand.useVal(b2), IROperand.useVal(a));
                }
            else
                {
                sum = new IRValue(ty);
                IRInsn* add = IRInsn.with(rop);
                add.setRes(sum);
                add.add(IROperand.useVal(a));
                add.add(IROperand.useVal(b2));
                gb.add(add);
                }
            gm = ppCtxStore(gb, gInto, off, sum, gm);
            }
        for (u32 h = (u32)0; h < nHist; h = h + (u32)1)
            {
            u32 off = (histAt + h) * (u32)8;
            IRValue* a = ppCtxLoad(gb, gInto, off, u8p, gm);
            gm = _ppLastMem;
            IRValue* b2 = ppCtxLoad(gb, gFrom, off, u8p, gm);
            gm = _ppLastMem;
            IRValue* cv = ppEmit(gb, String.withCString("Const"), String.withCString("I64"),
                                 IROperand.immI(((Number*)_ppHistCode.get(h)).asI64(), String.withCString("I64")), (IROperand*)0, (IROperand*)0);
            ppCall(gb, String.withCString("ParFnChunk$arrMerge"), u8p, IROperand.useVal(a), IROperand.useVal(b2), IROperand.useVal(cv), gm);
            gm = _ppLastMem;
            }
        IRInsn* gr = IRInsn.with(String.withCString("Return"));
        gr.add(IROperand.useVal(gm));
        gb.setTerm(gr);
        G.addBlock(gb);

        // ── fixCtx(self, off, from, to): a running total's second pass, one
        // ParFnChunk.fixRange per stored array (#272) ──
        IRFunc* F = (IRFunc*)0;
        if (_ppScanSt != (Array*)0)
            {
            F = new IRFunc();
            F.setName(String.withFormat("%s$fixCtx", stem.cString()));
            IRValue* fSelf = new IRValue(objT);
            IRValue* fOff = new IRValue(u8p);
            IRValue* fFrom = new IRValue(String.withCString("I64"));
            IRValue* fTo = new IRValue(String.withCString("I64"));
            IRValue* fMem = new IRValue(String.withCString("Mem"));
            F.addParam(fSelf);
            F.addParam(fOff);
            F.addParam(fFrom);
            F.addParam(fTo);
            F.addParam(fMem);
            IRBlock* fb = new IRBlock(String.withCString("bb_entry"));
            IRValue* fm = fMem;
            IRInsn* acc0 = (IRInsn*)reds.get((u32)0);
            String* rop = (String*)redOps.get((u32)0);
            i64 opc = rop.equals(String.withCString("Add")) || rop.equals(String.withCString("FAdd")) ? (i64)1
                    : rop.equals(String.withCString("Or")) ? (i64)2 : rop.equals(String.withCString("And")) ? (i64)3
                    : rop.equals(String.withCString("Xor")) ? (i64)4 : rop.hasPrefix(String.withCString("Min:")) ? (i64)5 : (i64)6;
            bool mmS = (opc == (i64)5 || opc == (i64)6) && rop.byteAt((u32)4) == (u8)'S';
            for (u32 q = (u32)0; q < _ppScanSt.count(); q = q + (u32)1)
                {
                IRInsn* st = (IRInsn*)_ppScanSt.get(q);
                String* ety = ((IROperand*)st.ops().get((u32)1)).val().ty();
                i64 eb = ppScanBits(ety);
                if (opc >= (i64)5)
                    eb = (eb & (i64)$B) | (mmS ? (i64)4 : (i64)0);
                i64 code = (i64)((u32)24 + ((Number*)_ppScanAt.get(q)).asU32() * (u32)8)
                         | ((i64)((u32)24 + nIn * (u32)8) << (i64)16)
                         | (eb << (i64)32) | (ppScanBits(acc0.res().ty()) << (i64)36) | (opc << (i64)40);
                IRValue* cv = ppEmit(fb, String.withCString("Const"), String.withCString("I64"), IROperand.immI(code, String.withCString("I64")), (IROperand*)0, (IROperand*)0);
                IRInsn* fc = IRInsn.with(String.withCString("Call"));
                fc.setCc(String.withCString("CallConv::Standard"));
                fc.add(IROperand.sym(String.withCString("ParFnChunk$fixRange")));
                fc.add(IROperand.useVal(fOff));
                fc.add(IROperand.useVal(fFrom));
                fc.add(IROperand.useVal(fTo));
                fc.add(IROperand.useVal(cv));
                fc.add(IROperand.useVal(fm));
                fm = new IRValue(String.withCString("Mem"));
                fc.setMemRes(fm);
                fb.add(fc);
                }
            IRInsn* fr = IRInsn.with(String.withCString("Return"));
            fr.add(IROperand.useVal(fm));
            fb.setTerm(fr);
            F.addBlock(fb);
            }

        // gpuSource(): the placeholder the printers fill: the tag, `auto;`,
        // and each reduction as `<field>=<op>;`, as the parser writes them.
        // The tag gives the block's goal: speed (fast maths on the GPU), or,
        // in a C or C++ build without -fgoal=speed, accuracy, so the kernels
        // give clang's answer (a float division rounds as the CPU's does).
        String* tagText = String.withFormat(optOutlinePrecise() ? "__XC_PAR_MSL_o%u%s__auto;" : "__XC_PAR_FAST_o%u%s__auto;",
                                            _ppOutN, optModTag().cString());
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            tagText.append(String.withFormat("%u=%s;", (u32)3 + nIn + i, ppRedWord((String*)redOps.get(i)).cString()));
        Array* tagBytes = new Array();
        for (u32 i = (u32)0; i < tagText.byteLength(); i = i + (u32)1)
            tagBytes.add((Object*)Number.with((u32)tagText.byteAt(i)));
        tagBytes.add((Object*)Number.with((u32)0));
        String* srcSym = String.withFormat("%s$src", stem.cString());
        m.addSym(IRSymbol.stringLit(srcSym, tagBytes));
        IRFunc* S = new IRFunc();
        S.setName(String.withFormat("%s$gpuSource", stem.cString()));
        S.setRet(u8p);
        IRValue* sSelf = new IRValue(objT);
        IRValue* sMem = new IRValue(String.withCString("Mem"));
        S.addParam(sSelf);
        S.addParam(sMem);
        IRBlock* sb = new IRBlock(String.withCString("bb_entry"));
        IRValue* sp = ppEmit(sb, String.withCString("AddrOf"), u8p, IROperand.sym(srcSym), (IROperand*)0, (IROperand*)0);
        IRInsn* sr = IRInsn.with(String.withCString("Return"));
        sr.add(IROperand.useVal(sp));
        sr.add(IROperand.useVal(sMem));
        sb.setTerm(sr);
        S.addBlock(sb);
        m.addFunc(S);
        m.addSym(IRSymbol.func(S.name(), String.withFormat("(%s) -> %s", objT.cString(), u8p.cString()), false, false));
        // gpuGlobal / gpuGlobalBytes (the globals the loop names) and
        // gpuLength (the bytes behind each pointer capture): what a GPU binds.
        String* gName = ppGpuGlobals(m, stem, objT, B, true);
        String* gbName = ppGpuGlobals(m, stem, objT, B, false);
        String* glName = ppGpuLength(m, stem, objT, recT, liveIns);
        String* groName = ppGpuReadsOnly(m, stem, objT, liveIns);
        String* gwaName = ppGpuWritesAllOwn(m, stem, objT, liveIns);
        Array* ftys = new Array();
        for (u32 i = (u32)0; i < nIn; i = i + (u32)1)
            ftys.add((Object*)((IRValue*)liveIns.get(i)).ty());
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            ftys.add((Object*)((IRInsn*)reds.get(i)).res().ty());
        // A block with an array reduction has no GPU version yet (#143): its
        // gpuSource stays the base's empty one, so it runs on the CPU.
        // A running total has none either: its passes are the CPU's (#272).
        if (nHist == (u32)0 && _ppScanSt == (Array*)0)
            {
            ParOutBlock* made = ParOutBlock.with(pcls, ftys);
            made.setWhere(_ppWarnAt);
            _ppMade.add((Object*)made);
            }
        // ── the class: ParFnChunk's vtable with the three replaced (they are
        // dispatched: Par.xc's ParFnChunkBase overrides them too) ──
        Array* slots = new Array();
        for (u32 k = (u32)0; k < baseVt.slots().count(); k = k + (u32)1)
            {
            String* s = (String*)baseVt.slots().get(k);
            if (k == (u32)0)
                s = String.withCString("ParFnChunk$vtbl");
            else if (s.equals(String.withCString("ParFnChunk$body")))
                s = W.name();
            else if (s.equals(String.withCString("ParFnChunk$resetCtx")))
                s = R.name();
            else if (s.equals(String.withCString("ParFnChunk$mergeCtx")))
                s = G.name();
            else if ((s.equals(String.withCString("ParChunk$gpuSource")) || s.equals(String.withCString("ParFnChunk$gpuSource"))) && nHist == (u32)0
                     && _ppScanSt == (Array*)0)
                s = S.name();
            else if (s.equals(String.withCString("ParFnChunk$fixCtx")) && F != (IRFunc*)0)
                s = F.name();
            else if (s.equals(String.withCString("ParChunk$gpuGlobal")))
                s = gName;
            else if (s.equals(String.withCString("ParChunk$gpuGlobalBytes")))
                s = gbName;
            else if (s.equals(String.withCString("ParChunk$gpuLength")))
                s = glName;
            else if (s.equals(String.withCString("ParChunk$gpuReadsOnly")))
                s = groName;
            else if (s.equals(String.withCString("ParChunk$gpuWritesAllOwn")))
                s = gwaName;
            slots.add((Object*)s);
            }
        String* vtName = String.withFormat("%s$vtbl", stem.cString());
        m.addSym(IRSymbol.vtable(vtName, slots));
        m.addFunc(B);
        m.addSym(IRSymbol.func(B.name(), String.withFormat("(%s) -> Void", recT.cString()), false, false));
        m.addFunc(W);
        m.addSym(IRSymbol.func(W.name(), String.withFormat("(%s, %s, I64, I64) -> Void", objT.cString(), u8p.cString()), false, false));
        m.addFunc(R);
        m.addSym(IRSymbol.func(R.name(), String.withFormat("(%s, %s) -> Void", objT.cString(), u8p.cString()), false, false));
        m.addFunc(G);
        if (F != (IRFunc*)0)
            m.addFunc(F);
        m.addSym(IRSymbol.func(G.name(), String.withFormat("(%s, %s, %s) -> Void", objT.cString(), u8p.cString(), u8p.cString()), false, false));
        // The block's name, as the learned device choices key it: file:line.
        String* label = fn.name();
        if (at != (IRInsn*)0)
            {
            String* path = (String*)IRDbg.files().get(at.dbgFile());
            if (path != (String*)0)
                label = String.withFormat("%s:%ld", path.lastPathComponent().cString(), (i32)at.dbgLine());
            }
        // Fused loops (cpFuseLoops): named after them all.
        if (_cpFuseNames != (Map*)0 && _cpFuseNames.get((Hashable*)L.header()) != (Object*)0)
            label = (String*)_cpFuseNames.get((Hashable*)L.header());
        // The runtime keeps each block's device choice and measurements by
        // this name: a second block from the same line (a macro, a nest on
        // one line) is told apart.
        if (_ppLabels == (Map*)0)
            _ppLabels = new Map();
        Number* seen = (Number*)_ppLabels.get((Hashable*)label);
        u32 nth = seen != (Number*)0 ? seen.asU32() + (u32)1 : (u32)1;
        _ppLabels.set((Hashable*)String.withString(label), (Object*)Number.with(nth));
        if (nth > (u32)1)
            label = String.withFormat("%s#%u", label.cString(), nth);
        Array* nameBytes = new Array();
        for (u32 i = (u32)0; i < label.byteLength(); i = i + (u32)1)
            nameBytes.add((Object*)Number.with((u32)label.byteAt(i)));
        nameBytes.add((Object*)Number.with((u32)0));
        String* strName = String.withFormat("%s$name", stem.cString());
        m.addSym(IRSymbol.stringLit(strName, nameBytes));

        // ── the call site, in the preheader ──
        IRValue* lo64 = ppConvertTo(P, ppPhiIn(iv, L, false), String.withCString("I64"));
        IRValue* hi64 = (IRValue*)0;
        _ppRematMem = hoistMem;
        if (rematLoads)
            hi64 = ppConvertTo(P, self.ppRematMem(P, bound, defOf, defBlk, L), String.withCString("I64"));
        else
            hi64 = ppConvertTo(P, remat ? ppRemat(P, bound, defOf) : bound, String.withCString("I64"));
        // The addresses of the loads the call site made (a std::vector's
        // begin and end), which no store of the block may reach, and the
        // bases those loads give (the vector's data), as read here.
        _ppBoundAddrs = hoistAddr;
        Array* loopBases = _ppGBase;
        _ppGBase = new Array();
        for (u32 q = (u32)0; q < loopBases.count(); q = q + (u32)1)
            {
            IRValue* gb = (IRValue*)loopBases.get(q);
            IRBlock* gbb = (IRBlock*)defBlk.get((Hashable*)gb);
            // Only a base the call site can make: a hoisted load's result, or
            // arithmetic over values from outside. Any other (a pointer the
            // loop steps, a phi) is in no guard term and stays as it is.
            bool made = gbb != (IRBlock*)0 && self.hasBlock(body, gbb)
                        && (_ppHoisted.get((Hashable*)gb) != (Object*)0 || ppInvariant(gb, L, defOf, defBlk, (u32)0));
            _ppGBase.add((Object*)(made ? self.ppRematMem(P, gb, defOf, defBlk, L) : gb));
            }
        hoistMem = _ppRematMem;
        if (le)
            hi64 = ppEmit(P, String.withCString("Add"), String.withCString("I64"), IROperand.useVal(hi64),
                          IROperand.immI((i64)1, String.withCString("I64")), (IROperand*)0);
        // Where a store of the loop may reach what the call site read, the
        // loop runs as it was, reading it each pass; the block runs otherwise.
        IRBlock* P0 = P;
        if (_ppInvLoads.count() > (u32)0)
            {
            IRValue* inv = self.ppInvGuard(P, lo64, hi64);
            IRBlock* Pc = new IRBlock(String.withFormat("%s_par", P.name().cString()));
            IRInsn* cb = IRInsn.with(String.withCString("CondBranch"));
            cb.copyDbg(P.term());
            cb.add(IROperand.useVal(inv));
            cb.add(IROperand.block(H));
            cb.add(IROperand.block(Pc));
            P.setTerm(cb);
            fn.blocks().insert(self.blockIndex(fn, P) + (u32)1, (Object*)Pc);
            P = Pc;
            }
        IRValue* nm = ppEmit(P, String.withCString("AddrOf"), u8p, IROperand.sym(strName), (IROperand*)0, (IROperand*)0);
        IRValue* nb2 = ppEmit(P, String.withCString("Const"), String.withCString("U32"), IROperand.immI((i64)bytes, String.withCString("U32")), (IROperand*)0, (IROperand*)0);
        IRValue* pm = hoistMem;
        IRValue* obj = ppCall(P, String.withCString("ParFnChunk$make"), objT, IROperand.useVal(nb2), IROperand.useVal(nm), (IROperand*)0, pm);
        pm = _ppLastMem;
        IRValue* isa = ppEmit(P, String.withCString("FieldAddr"), String.withCString("Ptr(Ptr(Void, unbanked), xt_data)"),
                              IROperand.useVal(obj), IROperand.immI((i64)0, String.withCString("U8")), (IROperand*)0);
        IRValue* vt = ppEmit(P, String.withCString("AddrOf"), String.withCString("Ptr(Void, unbanked)"), IROperand.sym(vtName), (IROperand*)0, (IROperand*)0);
        pm = ppStore(P, isa, vt, pm);
        IRValue* ctx = ppCall(P, String.withCString("ParFnChunk$ctx"), u8p, IROperand.useVal(obj), (IROperand*)0, (IROperand*)0, pm);
        pm = _ppLastMem;
        for (u32 i = (u32)0; i < nIn; i = i + (u32)1)
            pm = ppCtxStore(P, ctx, (u32)24 + i * (u32)8, (IRValue*)liveIns.get(i), pm);
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            {
            IRInsn* r = (IRInsn*)reds.get(i);
            pm = ppCtxStore(P, ctx, (u32)24 + (nIn + i) * (u32)8, ppPhiIn(r, L, false), pm);
            }
        // An array reduction's field holds the array itself: runOn folds the
        // chunks' copies into it, and a serial run updates it in place.
        for (u32 h = (u32)0; h < nHist; h = h + (u32)1)
            {
            IRValue* hb = (IRValue*)_ppHistBase.get(h);
            String* gname = ((String*)_ppHistKey.get(h)).substringFromByte((u32)1);
            IRValue* ha = ppEmit(P, String.withCString("AddrOf"), hb.ty(), IROperand.sym(gname), (IROperand*)0, (IROperand*)0);
            pm = ppCtxStore(P, ctx, (histAt + h) * (u32)8, ha, pm);
            }
        // Arrays that may be one: serial where their ranges overlap.
        _ppGuardMem = pm;
        IRValue* serial = ppOverlapGuard(P, lo64, hi64);
        pm = _ppGuardMem;
        _ppGBase = loopBases;
        IRInsn* runC = IRInsn.with(String.withCString("Call"));
        runC.setCc(String.withCString("CallConv::Standard"));
        if (at != (IRInsn*)0)
            runC.copyDbg(at);
        runC.add(IROperand.sym(String.withCString(_ppScanSt != (Array*)0 ? "ParFnChunk$runScanOn" : "ParFnChunk$runOn")));
        runC.add(IROperand.useVal(obj));
        runC.add(IROperand.useVal(lo64));
        runC.add(IROperand.useVal(hi64));
        runC.add(IROperand.useVal(serial));
        runC.add(IROperand.useVal(pm));
        pm = new IRValue(String.withCString("Mem"));
        runC.setMemRes(pm);
        P.add(runC);
        Array* results = new Array();
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            {
            IRInsn* r = (IRInsn*)reds.get(i);
            results.add((Object*)ppCtxLoad(P, ctx, (u32)24 + (nIn + i) * (u32)8, r.res().ty(), pm));
            pm = _ppLastMem;
            }
        IRInsn* rel = IRInsn.with(String.withCString("Release"));
        rel.add(IROperand.useVal(obj));
        rel.add(IROperand.useVal(pm));
        pm = new IRValue(String.withCString("Mem"));
        rel.setMemRes(pm);
        P.add(rel);
        if (P != P0)
            {
            // Versioned: the loop stays, for where the guard failed; its
            // exit and the block's meet in X, which merges the accumulators
            // and the memory, and goes on to E.
            IRBlock* X = new IRBlock(String.withFormat("%s_join", P.name().cString()));
            IRInsn* toX = IRInsn.with(String.withCString("Branch"));
            toX.copyDbg(P0.term());
            toX.add(IROperand.block(X));
            P.setTerm(toX);
            IRInsn* toE = IRInsn.with(String.withCString("Branch"));
            toE.copyDbg(P0.term());
            toE.add(IROperand.block(E));
            X.setTerm(toE);
            IRInsn* ht = H.term();
            for (u32 k = (u32)0; k < ht.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)ht.ops().get(k);
                if (o.kind() == (u8)OPK_BLOCK && o.blk() == E)
                    ht.ops().set(k, (Object*)IROperand.block(X));
                }
            for (u32 i = (u32)0; i < E.phis().count(); i = i + (u32)1)
                {
                IRInsn* phi = (IRInsn*)E.phis().get(i);
                for (u32 k = (u32)0; k < phi.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)phi.ops().get(k);
                    if (o.kind() == (u8)OPK_BLOCK && self.hasBlock(body, o.blk()))
                        phi.ops().set(k, (Object*)IROperand.block(X));
                    }
                }
            Array* olds = new Array();
            Array* news = new Array();
            for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
                {
                olds.add((Object*)((IRInsn*)reds.get(i)).res());
                news.add(results.get(i));
                }
            if (memLast != (IRValue*)0)
                {
                olds.add((Object*)memLast);
                news.add((Object*)pm);
                }
            fn.blocks().insert(self.blockIndex(fn, P) + (u32)1, (Object*)X);
            for (u32 i = (u32)0; i < olds.count(); i = i + (u32)1)
                {
                IRValue* ov = (IRValue*)olds.get(i);
                IRInsn* ph = IRInsn.with(String.withCString("Phi"));
                IRValue* pr = new IRValue(ov.ty());
                ph.setRes(pr);
                ph.add(IROperand.block(H));
                ph.add(IROperand.useVal(ov));
                ph.add(IROperand.block(P));
                ph.add(IROperand.useVal((IRValue*)news.get(i)));
                for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
                    {
                    IRBlock* ob = (IRBlock*)fn.blocks().get(b);
                    if (ob == X || self.hasBlock(body, ob))
                        continue;
                    for (u32 q = (u32)0; q < ob.phis().count(); q = q + (u32)1)
                        self.replaceUse((IRInsn*)ob.phis().get(q), ov, IROperand.useVal(pr));
                    for (u32 q = (u32)0; q < ob.insns().count(); q = q + (u32)1)
                        self.replaceUse((IRInsn*)ob.insns().get(q), ov, IROperand.useVal(pr));
                    if (ob.term() != (IRInsn*)0)
                        self.replaceUse(ob.term(), ov, IROperand.useVal(pr));
                    }
                X.addPhi(ph);
                }
            _ppHoisted = (Map*)0;
            return true;
            }
        IRInsn* jump = IRInsn.with(String.withCString("Branch"));
        jump.copyDbg(P.term());
        jump.add(IROperand.block(E));
        P.setTerm(jump);
        for (u32 i = (u32)0; i < E.phis().count(); i = i + (u32)1)
            {
            IRInsn* phi = (IRInsn*)E.phis().get(i);
            for (u32 k = (u32)0; k < phi.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)phi.ops().get(k);
                if (o.kind() == (u8)OPK_BLOCK && self.hasBlock(body, o.blk()))
                    phi.ops().set(k, (Object*)IROperand.block(P));
                }
            }
        for (u32 i = (u32)0; i < reds.count(); i = i + (u32)1)
            self.rewriteUsesTo(fn, ((IRInsn*)reds.get(i)).res(), IROperand.useVal((IRValue*)results.get(i)));
        if (memLast != (IRValue*)0)
            self.rewriteUsesTo(fn, memLast, IROperand.useVal(pm));
        Array* keep = new Array();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            if (!self.hasBlock(body, (IRBlock*)fn.blocks().get(b)))
                keep.add(fn.blocks().get(b));
        fn.setBlocks(keep);
        return true;
        }

    // XC_PAR_OUTLINE_TRACE: say which test a loop failed (always false).
    final bool ppNo(u8* why)
        {
        _ppLastWhy = String.withCString(why);
        if (ppEnvSet("XC_PAR_OUTLINE_TRACE"))
            Stdio.error(String.withFormat("outline: %s: not a block: %s\n", _ppWhere.cString(), why));
        return false;
        }

    // -Wpar-auto (optWarnParAuto()): a loop of the program's own lifted (why
    // 0) or left serial, and why, at its file:line:col, in xc's words.
    final void ppWarnAuto(String* why)
        {
        if (!optWarnParAuto() || _ppWarnAt == (String*)0)
            return;
        if (why == (String*)0)
            Stdio.error(String.withFormat("%s: warning: this loop became a 'par' block (--par-style)\n", _ppWarnAt.cString()));
        else
            Stdio.error(String.withFormat("%s: warning: this loop runs serially, not as a 'par' block (--par-style): %s\n",
                                          _ppWarnAt.cString(), why.cString()));
        _ppWarnAt = (String*)0;
        }

    // XC_PAR_OUTLINE_TRACE: say what became of a loop that was outlined.
    final void ppTrace(u8* how)
        {
        if (ppEnvSet("XC_PAR_OUTLINE_TRACE"))
            Stdio.error(String.withFormat("outline: %s: outlined, %s\n", _ppWhere.cString(), how));
        }

    static bool ppIntType(String* t)
        {
        return IRType.is(t, tyI32) || IRType.is(t, tyU32)
            || IRType.is(t, tyI64) || IRType.is(t, tyU64)
            || IRType.is(t, tyI16) || IRType.is(t, tyU16);
        }

    // Whether v is made of constants alone: Const, through widenings,
    // narrowings and reinterpretations.
    final bool ppConstChain(IRValue* v, Map* defOf, u32 depth)
        {
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == (IRInsn*)0 || depth > (u32)8)
            return false;
        if (d.isOp(opConst))
            return true;
        // Arithmetic on constants (`#define N (1024 * 1024)`, `D * H * W`).
        if (ppConstBinOp(d.opc()) && d.ops().count() == 2)
            {
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
                {
                IROperand* o = (IROperand*)d.ops().get(k);
                if (o.kind() == (u8)OPK_IMMI)
                    continue;
                if (o.kind() != (u8)OPK_USE || !ppConstChain(o.val(), defOf, depth + (u32)1))
                    return false;
                }
            return true;
            }
        if ((d.isOp(opZExt) || d.isOp(opSExt)
             || d.isOp(opTrunc) || d.isOp(opBitcast)) && d.ops().count() == 1
            && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            return ppConstChain(((IROperand*)d.ops().get((u32)0)).val(), defOf, depth + (u32)1);
        return false;
        }

    static bool ppConstBinOp(u16 op)
        {
        return op == opAdd || op == opSub
            || op == opMul || op == opShl
            || op == opAnd || op == opOr
            || op == opXor;
        }

    // A copy of a constant chain (ppConstChain), appended to b.
    final IRValue* ppRemat(IRBlock* b, IRValue* v, Map* defOf)
        {
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        IRInsn* c = IRInsn.withOpOf(d);
        IRValue* r = new IRValue(v.ty());
        c.setRes(r);
        if (d.isOp(opConst))
            c.add((IROperand*)d.ops().get((u32)0));
        else
            for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)d.ops().get(k);
                c.add(o.kind() == (u8)OPK_USE ? IROperand.useVal(ppRemat(b, o.val(), defOf)) : o);
                }
        b.add(c);
        return r;
        }

    final bool ppConstOne(IROperand* o, Map* defOf)
        {
        if (o.kind() == (u8)OPK_IMMI)
            return o.imm() == (i64)1;
        if (o.kind() != (u8)OPK_USE)
            return false;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
        // Through a widening: a range loop steps by `1` made a U8 and widened.
        while (d != (IRInsn*)0 && (d.isOp(opZExt) || d.isOp(opSExt)
                                  || d.isOp(opBitcast))
               && d.ops().count() == (u32)1 && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            d = (IRInsn*)defOf.get((Hashable*)((IROperand*)d.ops().get((u32)0)).val());
        if (d == (IRInsn*)0 || !d.isOp(opConst) || d.ops().count() != 1)
            return false;
        IROperand* c = (IROperand*)d.ops().get((u32)0);
        return c.kind() == (u8)OPK_IMMI && c.imm() == (i64)1;
        }

    // One instruction with a result, appended to b.
    final IRValue* ppEmit(IRBlock* b, String* op, String* ty, IROperand* a0, IROperand* a1, IROperand* a2)
        {
        IRInsn* n = IRInsn.with(op);
        IRValue* r = new IRValue(ty);
        n.setRes(r);
        if (a0 != (IROperand*)0) n.add(a0);
        if (a1 != (IROperand*)0) n.add(a1);
        if (a2 != (IROperand*)0) n.add(a2);
        b.add(n);
        return r;
        }

    final IRValue* ppStore(IRBlock* b, IRValue* addr, IRValue* v, IRValue* mem)
        {
        IRInsn* st = IRInsn.with(String.withCString("Store"));
        st.add(IROperand.useVal(addr));
        st.add(IROperand.useVal(v));
        st.add(IROperand.useVal(mem));
        IRValue* mo = new IRValue(String.withCString("Mem"));
        st.setMemRes(mo);
        b.add(st);
        return mo;
        }

    // The run-time check for the pairs ppParMemoryOk could not tell apart:
    // true when, for some pair, the bytes the loop touches in one over
    // [lo, hi) overlap those it touches in the other — unless the two are the
    // same array of the same element, where iteration i touches element i in
    // both and nothing else. A Bool, false where there is no pair.
    final IRValue* ppOverlapGuard(IRBlock* P, IRValue* lo64, IRValue* hi64)
        {
        String* bt = String.withCString("Bool");
        IRValue* acc = ppEmit(P, String.withCString("Const"), bt, IROperand.immI((i64)0, bt), (IROperand*)0, (IROperand*)0);
        for (u32 p = (u32)0; p < _ppPairA.count(); p = p + (u32)1)
            {
            u32 a = ((Number*)_ppPairA.get(p)).asU32();
            u32 b = ((Number*)_ppPairB.get(p)).asU32();
            IRValue* aAt = ppRangeOf(P, a, lo64, hi64);
            IRValue* aLo = _ppRangeLo;
            IRValue* aHi = _ppRangeHi;
            IRValue* bAt = ppRangeOf(P, b, lo64, hi64);
            IRValue* bLo = _ppRangeLo;
            IRValue* bHi = _ppRangeHi;
            IRValue* c1 = ppCmp(P, String.withCString("ULT"), aLo, bHi);
            IRValue* c2 = ppCmp(P, String.withCString("ULT"), bLo, aHi);
            IRValue* ov = ppEmit(P, String.withCString("And"), bt, IROperand.useVal(c1), IROperand.useVal(c2), (IROperand*)0);
            // One array (the same base): safe only when both touch each
            // iteration's elements the same way.
            if (((Number*)_ppGElem.get(a)).asU32() == ((Number*)_ppGElem.get(b)).asU32()
                && ((Number*)_ppGOff.get(a)).asI64() == ((Number*)_ppGOff.get(b)).asI64()
                && ((Number*)_ppGOffLo.get(a)).asI64() == ((Number*)_ppGOffLo.get(b)).asI64()
                && ((Number*)_ppGOffHi.get(a)).asI64() == ((Number*)_ppGOffHi.get(b)).asI64())
                {
                IRValue* diff = ppCmp(P, String.withCString("NE"), aAt, bAt);
                ov = ppEmit(P, String.withCString("And"), bt, IROperand.useVal(ov), IROperand.useVal(diff), (IROperand*)0);
                }
            acc = ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(acc), IROperand.useVal(ov), (IROperand*)0);
            }
        // A stored array beside a read-only one read within bounds away from
        // [i]: the byte ranges each can touch over [lo, hi) (#219).
        for (u32 p = (u32)0; _ppRangeA != (Array*)0 && p < _ppRangeA.count(); p = p + (u32)1)
            {
            u32 a = ((Number*)_ppRangeA.get(p)).asU32();
            u32 b = ((Number*)_ppRangeB.get(p)).asU32();
            self.ppRangeOf(P, a, lo64, hi64);
            IRValue* aLo = _ppRangeLo;
            IRValue* aHi = _ppRangeHi;
            self.ppBoundRange(P, b, lo64, hi64);
            IRValue* c1 = ppCmp(P, String.withCString("ULT"), aLo, _ppRangeHi);
            IRValue* c2 = ppCmp(P, String.withCString("ULT"), _ppRangeLo, aHi);
            IRValue* ov = ppEmit(P, String.withCString("And"), bt, IROperand.useVal(c1), IROperand.useVal(c2), (IROperand*)0);
            acc = ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(acc), IROperand.useVal(ov), (IROperand*)0);
            }
        String* i64t = String.withCString("I64");
        // A stored array beside a std::vector read anywhere (#705): the
        // vector's bytes are [begin, end), end its object's field 1, loaded
        // here. Serial unless end >= begin, the length is whole elements, and
        // the stored array's range misses it.
        for (u32 p = 0; _ppVecA != (Array*)0 && p < _ppVecA.count(); p = p + 1)
            {
            u32 s = ((Number*)_ppVecA.get(p)).asU32();
            u32 x = ((Number*)_ppVecB.get(p)).asU32();
            self.ppRangeOf(P, s, lo64, hi64);
            IRValue* sLo = _ppRangeLo;
            IRValue* sHi = _ppRangeHi;
            IRValue* bi = self.ppEmit(P, String.withCString("PtrToInt"), i64t, IROperand.useVal((IRValue*)_ppGBase.get(x)), (IROperand*)0, (IROperand*)0);
            IRValue* oi = self.ppEmit(P, String.withCString("PtrToInt"), i64t, IROperand.useVal((IRValue*)_ppVecObj.get(p)), (IROperand*)0, (IROperand*)0);
            IRValue* ei = self.ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(oi), IROperand.immI((i64)8, i64t), (IROperand*)0);
            IRValue* ep = self.ppEmit(P, String.withCString("IntToPtr"), String.withCString("Ptr(I64, unbanked)"), IROperand.useVal(ei), (IROperand*)0, (IROperand*)0);
            IRInsn* ld = IRInsn.with(String.withCString("Load"));
            IRValue* endv = new IRValue(i64t);
            IRValue* lm = new IRValue(String.withCString("Mem"));
            ld.setRes(endv);
            ld.setMemRes(lm);
            ld.add(IROperand.useVal(ep));
            ld.add(IROperand.useVal(_ppGuardMem));
            P.add(ld);
            _ppGuardMem = lm;
            IRValue* back = self.ppCmp(P, String.withCString("ULT"), endv, bi);
            IRValue* len = self.ppEmit(P, String.withCString("Sub"), i64t, IROperand.useVal(endv), IROperand.useVal(bi), (IROperand*)0);
            IRValue* es = self.ppEmit(P, String.withCString("Const"), i64t, IROperand.immI((i64)((Number*)_ppGElem.get(x)).asU32(), i64t), (IROperand*)0, (IROperand*)0);
            IRValue* rem = self.ppEmit(P, String.withCString("URem"), i64t, IROperand.useVal(len), IROperand.useVal(es), (IROperand*)0);
            IRValue* zero = self.ppEmit(P, String.withCString("Const"), i64t, IROperand.immI((i64)0, i64t), (IROperand*)0, (IROperand*)0);
            IRValue* ragged = self.ppCmp(P, String.withCString("NE"), rem, zero);
            IRValue* c1 = self.ppCmp(P, String.withCString("ULT"), sLo, endv);
            IRValue* c2 = self.ppCmp(P, String.withCString("ULT"), bi, sHi);
            IRValue* ov = self.ppEmit(P, String.withCString("And"), bt, IROperand.useVal(c1), IROperand.useVal(c2), (IROperand*)0);
            ov = self.ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(ov), IROperand.useVal(back), (IROperand*)0);
            ov = self.ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(ov), IROperand.useVal(ragged), (IROperand*)0);
            acc = self.ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(acc), IROperand.useVal(ov), (IROperand*)0);
            }
        // A stored pointer beside a read-only one read anywhere: apart only
        // in different heap blocks. Two pointers into one block share its
        // end (base + Par.spanOf); either span unknown counts as one block.
        for (u32 p = 0; _ppSpanA != (Array*)0 && p < _ppSpanA.count(); p = p + 1)
            {
            IRValue* ends[2];
            IRValue* unknown = (IRValue*)0;
            for (u32 w = 0; w < 2; w = w + 1)
                {
                u32 k = ((Number*)(w == 0 ? _ppSpanA : _ppSpanB).get(p)).asU32();
                IRValue* base = (IRValue*)_ppGBase.get(k);
                IRValue* at = self.ppEmit(P, String.withCString("PtrToInt"), i64t, IROperand.useVal(base), (IROperand*)0, (IROperand*)0);
                IRValue* pv = self.ppEmit(P, String.withCString("Bitcast"), String.withCString("Ptr(Void, unbanked)"), IROperand.useVal(base), (IROperand*)0, (IROperand*)0);
                u32 es = ((Number*)_ppGElem.get(k)).asU32();
                IRValue* esv = self.ppEmit(P, String.withCString("Const"), i64t, IROperand.immI((i64)(es == 0 ? 1 : es), i64t), (IROperand*)0, (IROperand*)0);
                IRValue* no = self.ppEmit(P, String.withCString("Const"), bt, IROperand.immI(0, bt), (IROperand*)0, (IROperand*)0);
                IRValue* sp = self.ppCall(P, String.withCString("Par$spanOf"), i64t, IROperand.useVal(pv), IROperand.useVal(esv), IROperand.useVal(no), _ppGuardMem);
                _ppGuardMem = _ppLastMem;
                IRValue* zero = self.ppEmit(P, String.withCString("Const"), i64t, IROperand.immI(0, i64t), (IROperand*)0, (IROperand*)0);
                IRValue* neg = self.ppCmp(P, String.withCString("SLT"), sp, zero);
                unknown = unknown == (IRValue*)0 ? neg
                          : self.ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(unknown), IROperand.useVal(neg), (IROperand*)0);
                ends[w] = self.ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(at), IROperand.useVal(sp), (IROperand*)0);
                }
            IRValue* same = self.ppCmp(P, String.withCString("EQ"), ends[0], ends[1]);
            IRValue* ov = self.ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(unknown), IROperand.useVal(same), (IROperand*)0);
            acc = self.ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(acc), IROperand.useVal(ov), (IROperand*)0);
            }
        return acc;
        }
    // Whether a store of the loop may reach a load the call site made in its
    // place (_ppBoundAddrs, 8 bytes each): the loop then runs as it was.
    final IRValue* ppInvGuard(IRBlock* P, IRValue* lo64, IRValue* hi64)
        {
        String* bt = String.withCString("Bool");
        IRValue* acc = ppEmit(P, String.withCString("Const"), bt, IROperand.immI((i64)0, bt), (IROperand*)0, (IROperand*)0);
        String* i64t = String.withCString("I64");
        for (u32 q = (u32)0; _ppBoundAddrs != (Array*)0 && q < _ppBoundAddrs.count(); q = q + (u32)1)
            {
            IRValue* addr = (IRValue*)_ppBoundAddrs.get(q);
            IRValue* aInt = self.ppEmit(P, String.withCString("PtrToInt"), i64t, IROperand.useVal(addr), (IROperand*)0, (IROperand*)0);
            IRValue* aEnd = self.ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(aInt), IROperand.immI((i64)8, i64t), (IROperand*)0);
            for (u32 k = (u32)0; k < _ppGBase.count(); k = k + (u32)1)
                {
                if (((Number*)_ppGStored.get(k)).asU32() == (u32)0)
                    continue;
                self.ppRangeOf(P, k, lo64, hi64);
                IRValue* c1 = self.ppCmp(P, String.withCString("ULT"), aInt, _ppRangeHi);
                IRValue* c2 = self.ppCmp(P, String.withCString("ULT"), _ppRangeLo, aEnd);
                IRValue* ov = self.ppEmit(P, String.withCString("And"), bt, IROperand.useVal(c1), IROperand.useVal(c2), (IROperand*)0);
                acc = self.ppEmit(P, String.withCString("Or"), bt, IROperand.useVal(acc), IROperand.useVal(ov), (IROperand*)0);
                }
            }
        return acc;
        }

    // Array k's base as an integer (its result), and the byte range [lo, hi)
    // the loop touches in it, in _ppRangeLo / _ppRangeHi.
    final IRValue* ppRangeOf(IRBlock* P, u32 k, IRValue* lo64, IRValue* hi64)
        {
        String* i64t = String.withCString("I64");
        String* key = (String*)_ppGKeys.get(k);
        IRValue* base = (IRValue*)_ppGBase.get(k);
        if (key.hasPrefix(String.withCString("@")))
            base = ppEmit(P, String.withCString("AddrOf"), base.ty(),
                          IROperand.sym(key.substringFromByte((u32)1)), (IROperand*)0, (IROperand*)0);
        IRValue* at = ppEmit(P, String.withCString("PtrToInt"), i64t, IROperand.useVal(base), (IROperand*)0, (IROperand*)0);
        IRValue* es = ppEmit(P, String.withCString("Const"), i64t,
                             IROperand.immI((i64)((Number*)_ppGElem.get(k)).asU32(), i64t), (IROperand*)0, (IROperand*)0);
        // Elements k * lo + c0 to k * (hi - 1) + c1, inclusive: [k * lo + c0,
        // k * hi - k + c1 + 1), in bytes.
        i64 kk = ((Number*)_ppGOff.get(k)).asI64();
        i64 c0 = ((Number*)_ppGOffLo.get(k)).asI64();
        i64 c1 = ((Number*)_ppGOffHi.get(k)).asI64();
        IRValue* kv = ppEmit(P, String.withCString("Const"), i64t, IROperand.immI(kk, i64t), (IROperand*)0, (IROperand*)0);
        IRValue* c0v = ppEmit(P, String.withCString("Const"), i64t, IROperand.immI(c0, i64t), (IROperand*)0, (IROperand*)0);
        IRValue* c1v = ppEmit(P, String.withCString("Const"), i64t, IROperand.immI(c1 + (i64)1 - kk, i64t), (IROperand*)0, (IROperand*)0);
        IRValue* le = ppEmit(P, String.withCString("Mul"), i64t, IROperand.useVal(lo64), IROperand.useVal(kv), (IROperand*)0);
        le = ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(le), IROperand.useVal(c0v), (IROperand*)0);
        IRValue* he = ppEmit(P, String.withCString("Mul"), i64t, IROperand.useVal(hi64), IROperand.useVal(kv), (IROperand*)0);
        he = ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(he), IROperand.useVal(c1v), (IROperand*)0);
        IRValue* lb = ppEmit(P, String.withCString("Mul"), i64t, IROperand.useVal(le), IROperand.useVal(es), (IROperand*)0);
        IRValue* hb = ppEmit(P, String.withCString("Mul"), i64t, IROperand.useVal(he), IROperand.useVal(es), (IROperand*)0);
        _ppRangeLo = ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(at), IROperand.useVal(lb), (IROperand*)0);
        _ppRangeHi = ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(at), IROperand.useVal(hb), (IROperand*)0);
        return at;
        }

    // A bound term: [kind, c, value] (PP_BND_*; the value a Number where the
    // kind has none).
    final Array* ppBndTerm(u32 kind, i64 c, Object* v)
        {
        Array* t = new Array();
        t.add((Object*)Number.with(kind));
        t.add((Object*)Number.withI64(c));
        t.add(v == (Object*)0 ? (Object*)Number.with((u32)0) : v);
        return t;
        }

    final u32 ppBndKind(Array* t)
        {
        return ((Number*)t.get((u32)0)).asU32();
        }

    final i64 ppBndC(Array* t)
        {
        return ((Number*)t.get((u32)1)).asI64();
        }

    // The current access's low and high bounds (_ppBnd*) as terms.
    final Array* ppLoTerm(void)
        {
        return self.ppBndTerm(_ppBndLoIv ? (u32)PP_BND_IV : (u32)PP_BND_CONST, _ppBndLoC, (Object*)0);
        }

    final Array* ppHiTerm(void)
        {
        if (_ppBndHiV != (IRValue*)0)
            return self.ppBndTerm(_ppBndHiSx ? (u32)PP_BND_VALS : (u32)PP_BND_VALZ, _ppBndHiC, (Object*)_ppBndHiV);
        return self.ppBndTerm(_ppBndHiIv ? (u32)PP_BND_IV : (u32)PP_BND_CONST, _ppBndHiC, (Object*)0);
        }

    // Add term t to a list: a term of its kind (and value) already there
    // takes the lower c (a low bound) or the higher (a high one).
    final void ppAddBndTerm(Array* list, Array* t, bool high)
        {
        u32 kind = self.ppBndKind(t);
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            {
            Array* u = (Array*)list.get(i);
            if (self.ppBndKind(u) != kind)
                continue;
            if (kind >= (u32)PP_BND_VALZ && u.get((u32)2) != t.get((u32)2))
                continue;
            i64 c = self.ppBndC(t);
            if (high ? c > self.ppBndC(u) : c < self.ppBndC(u))
                u.set((u32)1, (Object*)Number.withI64(c));
            return;
            }
        list.add((Object*)t);
        }

    // A term's element index at the call site, as I64: c, lo + c (a low
    // bound) or hi - 1 + c (a high one), or the value, extended, + c.
    final IRValue* ppBndTermAt(IRBlock* P, Array* t, IRValue* lo64, IRValue* hi64, bool high)
        {
        String* i64t = String.withCString("I64");
        u32 kind = self.ppBndKind(t);
        i64 c = self.ppBndC(t) - ((high && kind == (u32)PP_BND_IV) ? (i64)1 : (i64)0);
        IRValue* cv = ppEmit(P, String.withCString("Const"), i64t, IROperand.immI(c, i64t), (IROperand*)0, (IROperand*)0);
        if (kind == (u32)PP_BND_CONST)
            return cv;
        IRValue* x = high ? hi64 : lo64;
        if (kind >= (u32)PP_BND_VALZ)
            {
            x = (IRValue*)t.get((u32)2);
            if (!IRType.is(x.ty(), tyI64))
                {
                String* op = IRType.bytes(x.ty()) >= (u32)8 ? String.withCString("Bitcast")
                             : (kind == (u32)PP_BND_VALS ? String.withCString("SExt") : String.withCString("ZExt"));
                x = ppEmit(P, op, i64t, IROperand.useVal(x), (IROperand*)0, (IROperand*)0);
                }
            }
        return ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(x), IROperand.useVal(cv), (IROperand*)0);
        }

    // The lower (or higher, when high) of a and b, signed; b alone if a is 0.
    final IRValue* ppBndPick(IRBlock* P, IRValue* a, IRValue* b, bool high)
        {
        if (a == (IRValue*)0)
            return b;
        IRValue* bWins = high ? ppCmp(P, String.withCString("SLT"), a, b) : ppCmp(P, String.withCString("SLT"), b, a);
        IRInsn* sel = IRInsn.with(String.withCString("Select"));
        IRValue* r = new IRValue(String.withCString("I64"));
        sel.setRes(r);
        sel.add(IROperand.useVal(bWins));
        sel.add(IROperand.useVal(b));
        sel.add(IROperand.useVal(a));
        P.add(sel);
        return r;
        }

    // Array k's bounded byte range over [lo, hi), in _ppRangeLo / _ppRangeHi:
    // elements from its low bound (lo + c, or c) to its high bound
    // ((hi - 1) + c, or c, and never below the low bound), inclusive (#219).
    final void ppBoundRange(IRBlock* P, u32 k, IRValue* lo64, IRValue* hi64)
        {
        String* i64t = String.withCString("I64");
        String* key = (String*)_ppGKeys.get(k);
        IRValue* base = (IRValue*)_ppGBase.get(k);
        if (key.hasPrefix(String.withCString("@")))
            base = ppEmit(P, String.withCString("AddrOf"), base.ty(),
                          IROperand.sym(key.substringFromByte((u32)1)), (IROperand*)0, (IROperand*)0);
        IRValue* at = ppEmit(P, String.withCString("PtrToInt"), i64t, IROperand.useVal(base), (IROperand*)0, (IROperand*)0);
        IRValue* es = ppEmit(P, String.withCString("Const"), i64t,
                             IROperand.immI((i64)((Number*)_ppGElem.get(k)).asU32(), i64t), (IROperand*)0, (IROperand*)0);
        Array* lts = (Array*)_ppGLoT.get(k);
        Array* hts = (Array*)_ppGHiT.get(k);
        IRValue* le = (IRValue*)0;
        IRValue* he = (IRValue*)0;
        if (lts.count() == (u32)1 && hts.count() == (u32)1 && ppBndKind((Array*)hts.get((u32)0)) <= (u32)PP_BND_IV)
            {
            // One term each, neither a value: as the bounds always were.
            bool loIv = ppBndKind((Array*)lts.get((u32)0)) == (u32)PP_BND_IV;
            bool hiIv = ppBndKind((Array*)hts.get((u32)0)) == (u32)PP_BND_IV;
            IRValue* loC = ppEmit(P, String.withCString("Const"), i64t, IROperand.immI(ppBndC((Array*)lts.get((u32)0)), i64t), (IROperand*)0, (IROperand*)0);
            IRValue* hiC = ppEmit(P, String.withCString("Const"), i64t,
                                  IROperand.immI(ppBndC((Array*)hts.get((u32)0)) - (hiIv ? (i64)1 : (i64)0), i64t), (IROperand*)0, (IROperand*)0);
            le = loIv ? ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(lo64), IROperand.useVal(loC), (IROperand*)0) : loC;
            he = hiIv ? ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(hi64), IROperand.useVal(hiC), (IROperand*)0) : hiC;
            }
        else
            {
            // The lowest low term and the highest high one, at run time.
            for (u32 t = (u32)0; t < lts.count(); t = t + (u32)1)
                le = self.ppBndPick(P, le, self.ppBndTermAt(P, (Array*)lts.get(t), lo64, hi64, false), false);
            for (u32 t = (u32)0; t < hts.count(); t = t + (u32)1)
                he = self.ppBndPick(P, he, self.ppBndTermAt(P, (Array*)hts.get(t), lo64, hi64, true), true);
            }
        IRValue* below = ppCmp(P, String.withCString("SLT"), he, le);
        IRInsn* sel = IRInsn.with(String.withCString("Select"));
        IRValue* hc = new IRValue(i64t);
        sel.setRes(hc);
        sel.add(IROperand.useVal(below));
        sel.add(IROperand.useVal(le));
        sel.add(IROperand.useVal(he));
        P.add(sel);
        IRValue* one = ppEmit(P, String.withCString("Const"), i64t, IROperand.immI((i64)1, i64t), (IROperand*)0, (IROperand*)0);
        IRValue* hx = ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(hc), IROperand.useVal(one), (IROperand*)0);
        IRValue* lb = ppEmit(P, String.withCString("Mul"), i64t, IROperand.useVal(le), IROperand.useVal(es), (IROperand*)0);
        IRValue* hb = ppEmit(P, String.withCString("Mul"), i64t, IROperand.useVal(hx), IROperand.useVal(es), (IROperand*)0);
        _ppRangeLo = ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(at), IROperand.useVal(lb), (IROperand*)0);
        _ppRangeHi = ppEmit(P, String.withCString("Add"), i64t, IROperand.useVal(at), IROperand.useVal(hb), (IROperand*)0);
        }

    // Whether v can bound an inner counter at the call site: an integer that
    // no block of the loop being judged defines (a value from before the
    // loop, or a parameter), so it is one of the block's live-ins.
    final bool ppIntBound(IRValue* v)
        {
        String* t = v.ty();
        if (t == (String*)0 || IRType.bytes(t) == (u32)0
            || !(t.hasPrefix(String.withCString("I")) || t.hasPrefix(String.withCString("U"))))
            return false;
        for (u32 b = (u32)0; b < _ppBodyBlocks.count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)_ppBodyBlocks.get(b);
            for (u32 part = (u32)0; part < (u32)2; part = part + (u32)1)
                {
                Array* list = part == (u32)0 ? blk.phis() : blk.insns();
                for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
                    if (((IRInsn*)list.get(i)).res() == v)
                        return false;
                }
            }
        return true;
        }

    // An index that is an inner loop's counter (#219): a phi in a block of the
    // loop being judged, from a constant on entry, stepping up by a constant
    // from a latch that branches back on a compare of the counter (or its
    // next value) against the iteration (i + c) or a constant. Sets _ppBndOk
    // and the bounds: low the start, high the bound plus one (the latch tests
    // after the body, so the last value run may reach the bound itself).
    final void ppBoundIndex(IRValue* idx, IRValue* iv, Map* defOf)
        {
        IRValue* x = ppStripExt(idx, defOf);
        if (x == iv || _ppBodyBlocks == (Array*)0)
            return;
        IRBlock* H = (IRBlock*)0;
        IRInsn* phi = (IRInsn*)0;
        for (u32 b = (u32)0; b < _ppBodyBlocks.count() && phi == (IRInsn*)0; b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)_ppBodyBlocks.get(b);
            for (u32 i = (u32)0; i < blk.phis().count(); i = i + (u32)1)
                if (((IRInsn*)blk.phis().get(i)).res() == x)
                    {
                    phi = (IRInsn*)blk.phis().get(i);
                    H = blk;
                    }
            }
        if (phi == (IRInsn*)0 || phi.ops().count() != (u32)4)
            return;
        for (u32 side = (u32)0; side < (u32)2; side = side + (u32)1)
            {
            IROperand* lb = (IROperand*)phi.ops().get(side * (u32)2);
            IROperand* lv = (IROperand*)phi.ops().get(side * (u32)2 + (u32)1);
            IROperand* iv0 = (IROperand*)phi.ops().get(((u32)1 - side) * (u32)2 + (u32)1);
            if (lb.kind() != (u8)OPK_BLOCK || lb.blk() == (IRBlock*)0 || lv.kind() != (u8)OPK_USE || lv.val() == (IRValue*)0)
                continue;
            IRInsn* t = lb.blk().term();
            if (t == (IRInsn*)0)
                continue;
            bool toT = false;
            bool top = false; // H tests before the body (as clang writes a for)
            if (t.isOp(opCondBranch) && t.ops().count() == 3)
                {
                // Rotated: the latch tests and branches back to H.
                IROperand* tt = (IROperand*)t.ops().get((u32)1);
                IROperand* tf = (IROperand*)t.ops().get((u32)2);
                toT = tt.kind() == (u8)OPK_BLOCK && tt.blk() == H;
                bool toF = tf.kind() == (u8)OPK_BLOCK && tf.blk() == H;
                if (toT == toF)
                    continue;
                }
            else if (t.isOp(opBranch) && t.ops().count() >= 1
                     && ((IROperand*)t.ops().get((u32)0)).kind() == (u8)OPK_BLOCK && ((IROperand*)t.ops().get((u32)0)).blk() == H)
                {
                // As clang writes it (for.cond): H tests before the body, and
                // the latch only branches back. The edge that stays in the
                // loop goes to a block between H and the latch.
                IRInsn* ht = H.term();
                if (ht == (IRInsn*)0 || !ht.isOp(opCondBranch) || ht.ops().count() != 3)
                    continue;
                // The inner loop: the blocks that reach the latch without
                // passing H (the walk the loop finder takes).
                Array* inner = new Array();
                Array* wl = new Array();
                wl.add((Object*)lb.blk());
                while (wl.count() > (u32)0 && _ppFn != (IRFunc*)0)
                    {
                    IRBlock* nb = (IRBlock*)wl.get(wl.count() - (u32)1);
                    wl.removeLast();
                    if (nb == H || self.hasBlock(inner, nb))
                        continue;
                    inner.add((Object*)nb);
                    Array* ps = self.lrcPreds(_ppFn, nb);
                    for (u32 q = (u32)0; q < ps.count(); q = q + (u32)1)
                        wl.add(ps.get(q));
                    }
                IROperand* ht0 = (IROperand*)ht.ops().get((u32)1);
                IROperand* ht1 = (IROperand*)ht.ops().get((u32)2);
                bool tIn = ht0.kind() == (u8)OPK_BLOCK && self.hasBlock(inner, ht0.blk());
                bool fIn = ht1.kind() == (u8)OPK_BLOCK && self.hasBlock(inner, ht1.blk());
                if (tIn == fIn)
                    continue;
                toT = tIn;
                top = true;
                t = ht;
                }
            else
                continue;
            i64 start = (i64)0;
            if (!self.constValue(defOf, iv0, &start))
                continue;
            IRInsn* nx = (IRInsn*)defOf.get((Hashable*)lv.val());
            if (nx == (IRInsn*)0 || !nx.isOp(opAdd) || nx.ops().count() != 2)
                continue;
            IROperand* n0 = (IROperand*)nx.ops().get((u32)0);
            IROperand* n1 = (IROperand*)nx.ops().get((u32)1);
            i64 step = (i64)0;
            bool okStep = (n0.kind() == (u8)OPK_USE && n0.val() == x && self.constValue(defOf, n1, &step))
                          || (n1.kind() == (u8)OPK_USE && n1.val() == x && self.constValue(defOf, n0, &step));
            if (!okStep || step <= (i64)0)
                continue;
            IROperand* c = (IROperand*)t.ops().get((u32)0);
            if (c.kind() != (u8)OPK_USE || c.val() == (IRValue*)0)
                continue;
            IRInsn* cmp = (IRInsn*)defOf.get((Hashable*)c.val());
            if (cmp == (IRInsn*)0 || !cmp.isOp(opICmp) || cmp.ops().count() != 2 || cmp.pred() == (String*)0)
                continue;
            IROperand* ca = (IROperand*)cmp.ops().get((u32)0);
            if (ca.kind() != (u8)OPK_USE || ca.val() == (IRValue*)0)
                continue;
            IRValue* cav = ppStripExt(ca.val(), defOf);
            if (cav != x && cav != lv.val())
                continue;
            // The compare that keeps the loop going: `<` or `<=`, as the
            // branch reads it (its true edge back, or its false edge with the
            // opposite compare).
            String* pr = cmp.pred();
            bool lt = toT ? (pr.equals(String.withCString("ULT")) || pr.equals(String.withCString("SLT")))
                          : (pr.equals(String.withCString("UGE")) || pr.equals(String.withCString("SGE")));
            bool le = toT ? (pr.equals(String.withCString("ULE")) || pr.equals(String.withCString("SLE")))
                          : (pr.equals(String.withCString("UGT")) || pr.equals(String.withCString("SGT")));
            if (!lt && !le)
                continue;
            // The bound: a constant, i, or i + c / c + i / i - c; or an
            // integer from outside the loop being judged (nbody's `j < n`),
            // which the call site has, extended as the compare reads it.
            IROperand* bo = (IROperand*)cmp.ops().get((u32)1);
            bool hiIv = false;
            i64 hiC = (i64)0;
            _ppBndHiV = (IRValue*)0;
            if (self.constValue(defOf, bo, &hiC))
                hiIv = false;
            else if (bo.kind() == (u8)OPK_USE && ppStripExt(bo.val(), defOf) == iv)
                hiIv = true;
            else if (bo.kind() == (u8)OPK_USE && self.ppIntBound(bo.val()))
                {
                _ppBndHiV = bo.val();
                _ppBndHiSx = pr.hasPrefix(String.withCString("S"));
                }
            else if (bo.kind() == (u8)OPK_USE)
                {
                IRInsn* bd = (IRInsn*)defOf.get((Hashable*)ppStripExt(bo.val(), defOf));
                if (bd == (IRInsn*)0 || bd.ops().count() != (u32)2
                    || !(bd.isOp(opAdd) || bd.isOp(opSub)))
                    continue;
                IROperand* b0 = (IROperand*)bd.ops().get((u32)0);
                IROperand* b1 = (IROperand*)bd.ops().get((u32)1);
                bool sub = bd.isOp(opSub);
                i64 k = (i64)0;
                if (b0.kind() == (u8)OPK_USE && ppStripExt(b0.val(), defOf) == iv && self.constValue(defOf, b1, &k))
                    hiC = sub ? (i64)0 - k : k;
                else if (!sub && b1.kind() == (u8)OPK_USE && ppStripExt(b1.val(), defOf) == iv && self.constValue(defOf, b0, &k))
                    hiC = k;
                else
                    continue;
                hiIv = true;
                }
            else
                continue;
            _ppBndOk = true;
            _ppBndLoIv = false;
            _ppBndLoC = start;
            _ppBndHiIv = hiIv;
            // The highest value the body runs with, from the bound: below it
            // (`<`) or at it (`<=`) where the test reads the value the body
            // is about to run with (H's test, or the latch's of the next
            // value); a step past that where the latch tests the value just
            // run.
            _ppBndHiC = hiC + (lt ? (i64)0 - (i64)1 : (i64)0) + ((!top && cav == x) ? step : (i64)0);
            return;
            }
        }

    final IRValue* ppCmp(IRBlock* P, String* pred, IRValue* a, IRValue* b)
        {
        IRInsn* c = IRInsn.with(String.withCString("ICmp"));
        IRValue* r = new IRValue(String.withCString("Bool"));
        c.setRes(r);
        c.setPred(pred);
        c.add(IROperand.useVal(a));
        c.add(IROperand.useVal(b));
        P.add(c);
        return r;
        }

    // Field k of the record `rec` (a struct pointer), loaded / stored.
    final IRValue* ppFieldLoad(IRBlock* b, IRValue* rec, u32 k, String* ty, IRValue* mem)
        {
        IRValue* p = ppEmit(b, String.withCString("FieldAddr"), String.withFormat("Ptr(%s, unbanked)", ty.cString()),
                            IROperand.useVal(rec), IROperand.immI((i64)k, String.withCString("U8")), (IROperand*)0);
        IRInsn* ld = IRInsn.with(String.withCString("Load"));
        IRValue* r = new IRValue(ty);
        _ppLastMem = new IRValue(String.withCString("Mem"));
        ld.setRes(r);
        ld.setMemRes(_ppLastMem);
        ld.add(IROperand.useVal(p));
        ld.add(IROperand.useVal(mem));
        b.add(ld);
        return r;
        }

    final IRValue* ppFieldStore(IRBlock* b, IRValue* rec, u32 k, IRValue* v, IRValue* mem)
        {
        IRValue* p = ppEmit(b, String.withCString("FieldAddr"), String.withFormat("Ptr(%s, unbanked)", v.ty().cString()),
                            IROperand.useVal(rec), IROperand.immI((i64)k, String.withCString("U8")), (IROperand*)0);
        return ppStore(b, p, v, mem);
        }

    // The address of the record's slot at byte `off`, typed as a T*.
    final IRValue* ppSlot(IRBlock* b, IRValue* ctx, u32 off, String* ty)
        {
        IRValue* p = ctx;
        if (off != (u32)0)
            {
            // An ElementAddr's index is a value, never an immediate.
            IRValue* ix = ppEmit(b, String.withCString("Const"), String.withCString("I64"),
                                 IROperand.immI((i64)off, String.withCString("I64")), (IROperand*)0, (IROperand*)0);
            p = ppEmit(b, String.withCString("ElementAddr"), String.withCString("Ptr(U8, unbanked)"),
                       IROperand.useVal(ctx), IROperand.useVal(ix), (IROperand*)0);
            }
        return ppEmit(b, String.withCString("Bitcast"), String.withFormat("Ptr(%s, unbanked)", ty.cString()),
                      IROperand.useVal(p), (IROperand*)0, (IROperand*)0);
        }

    final IRValue* ppCtxLoad(IRBlock* b, IRValue* ctx, u32 off, String* ty, IRValue* mem)
        {
        IRValue* p = ppSlot(b, ctx, off, ty);
        IRInsn* ld = IRInsn.with(String.withCString("Load"));
        IRValue* r = new IRValue(ty);
        _ppLastMem = new IRValue(String.withCString("Mem"));
        ld.setRes(r);
        ld.setMemRes(_ppLastMem);
        ld.add(IROperand.useVal(p));
        ld.add(IROperand.useVal(mem));
        b.add(ld);
        return r;
        }

    final IRValue* ppCtxStore(IRBlock* b, IRValue* ctx, u32 off, IRValue* v, IRValue* mem)
        {
        return ppStore(b, ppSlot(b, ctx, off, v.ty()), v, mem);
        }

    final IRValue* ppCall(IRBlock* b, String* callee, String* ty, IROperand* a0, IROperand* a1, IROperand* a2, IRValue* mem)
        {
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.setCc(String.withCString("CallConv::Standard"));
        c.add(IROperand.sym(callee));
        if (a0 != (IROperand*)0) c.add(a0);
        if (a1 != (IROperand*)0) c.add(a1);
        if (a2 != (IROperand*)0) c.add(a2);
        c.add(IROperand.useVal(mem));
        IRValue* r = new IRValue(ty);
        c.setRes(r);
        _ppLastMem = new IRValue(String.withCString("Mem"));
        c.setMemRes(_ppLastMem);
        b.add(c);
        return r;
        }

    // v as an integer of type `to` (widened by its own signedness, or cut).
    final IRValue* ppConvertTo(IRBlock* b, IRValue* v, String* to)
        {
        u32 have = IRType.bytes(v.ty());
        u32 want = IRType.bytes(to);
        if (have == want)
            {
            if (v.ty().equals(to))
                return v;
            return ppEmit(b, String.withCString("Bitcast"), to, IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
            }
        String* op = have > want ? String.withCString("Trunc")
                   : v.ty().hasPrefix(String.withCString("U")) ? String.withCString("ZExt") : String.withCString("SExt");
        return ppEmit(b, op, to, IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
        }

    // The identity of a reduction operator: 0 for + ^ |, 1 for *, all ones for &.
    final IRValue* ppIdentity(IRBlock* b, String* ty, String* op)
        {
        // A maximum starts at the type's least value, a minimum at its
        // greatest; floats at -inf and +inf.
        if (op.hasPrefix(String.withCString("Min:")) || op.hasPrefix(String.withCString("Max:")))
            {
            bool isMax = op.hasPrefix(String.withCString("Max:"));
            u8 kind = op.byteAt((u32)4);
            if (kind == (u8)'F')
                return ppEmit(b, String.withCString("Const"), ty,
                              IROperand.immF(String.withCString(isMax ? "fff0000000000000" : "7ff0000000000000"), ty), (IROperand*)0, (IROperand*)0);
            u32 bits = IRType.bytes(ty) * (u32)8;
            i64 v = (i64)0;
            if (kind == (u8)'U')
                v = isMax ? (i64)0 : (i64)0 - (i64)1;
            else
                {
                i64 top = bits >= (u32)64 ? (i64)$7FFFFFFFFFFFFFFF : ((i64)1 << (i64)(bits - (u32)1)) - (i64)1;
                v = isMax ? (i64)0 - top - (i64)1 : top;
                }
            return ppEmit(b, String.withCString("Const"), ty, IROperand.immI(v, ty), (IROperand*)0, (IROperand*)0);
            }
        if (op.equals(String.withCString("FMul")))
            return ppEmit(b, String.withCString("Const"), ty, IROperand.immF(String.withCString("3ff0000000000000"), ty), (IROperand*)0, (IROperand*)0);
        if (op.equals(String.withCString("Mul")))
            return ppEmit(b, String.withCString("Const"), ty, IROperand.immI((i64)1, ty), (IROperand*)0, (IROperand*)0);
        if (op.equals(String.withCString("And")))
            return ppEmit(b, String.withCString("Const"), ty, IROperand.immI((i64)0 - (i64)1, ty), (IROperand*)0, (IROperand*)0);
        return ppZero(b, ty);
        }

    final IRValue* ppZero(IRBlock* b, String* ty)
        {
        if (ty.hasPrefix(String.withCString("F")))
            return ppEmit(b, String.withCString("Const"), ty, IROperand.immF(String.withCString("0000000000000000"), ty), (IROperand*)0, (IROperand*)0);
        return ppEmit(b, String.withCString("Const"), ty, IROperand.immI((i64)0, ty), (IROperand*)0, (IROperand*)0);
        }

    final void ppShapeRow(void)
        {
        if (_ppAtIv)
            {
            _ppOff = _ppRowC;
            _ppOffLo = _ppRowLo;
            _ppOffHi = _ppRowHi;
            }
        }

    final bool ppAddrKey(IRValue* addr, IRValue* iv, Map* defOf)
        {
        _ppKey = (String*)0;
        _ppAtIv = false;
        _ppBndOk = false;
        _ppBndHiV = (IRValue*)0;
        _ppBndHiSx = false;
        _ppOff = (i64)1;
        _ppOffLo = (i64)0;
        _ppOffHi = (i64)0;
        _ppAddrTy = addr.ty();
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)addr);
        // A field of an element, or of a struct in one: the element's (its
        // array, its index, its size).
        IRInsn* fd = d;
        for (u32 dd = 0; dd < 8 && fd != (IRInsn*)0 && fd.isOp(opFieldAddr)
             && fd.ops().count() >= (u32)1 && ((IROperand*)fd.ops().get((u32)0)).kind() == (u8)OPK_USE; dd = dd + (u32)1)
            {
            IRInsn* fb = (IRInsn*)defOf.get((Hashable*)((IROperand*)fd.ops().get((u32)0)).val());
            if (fb != (IRInsn*)0 && fb.isOp(opElementAddr) && fb.res() != (IRValue*)0)
                {
                d = fb;
                _ppAddrTy = fb.res().ty();
                }
            fd = fb;
            }
        IRValue* base = addr;
        if (d != (IRInsn*)0 && d.isOp(opElementAddr) && d.ops().count() == 2)
            {
            IROperand* bo = (IROperand*)d.ops().get((u32)0);
            IROperand* io = (IROperand*)d.ops().get((u32)1);
            if (bo.kind() != (u8)OPK_USE)
                return false;
            base = bo.val();
            if (io.kind() == (u8)OPK_USE)
                {
                IRValue* x = io.val();
                IRInsn* xd = (IRInsn*)defOf.get((Hashable*)x);
                if (xd != (IRInsn*)0 && (xd.isOp(opSExt) || xd.isOp(opZExt))
                    && xd.ops().count() == (u32)1 && ((IROperand*)xd.ops().get((u32)0)).kind() == (u8)OPK_USE)
                    x = ((IROperand*)xd.ops().get((u32)0)).val();
                _ppAtIv = x == iv;
                // [i + c] / [i - c]: the iteration's own element, c further on.
                if (!_ppAtIv)
                    {
                    IRInsn* ad = (IRInsn*)defOf.get((Hashable*)x);
                    if (ad != (IRInsn*)0 && (ad.isOp(opAdd) || ad.isOp(opSub))
                        && ad.ops().count() == (u32)2)
                        {
                        IROperand* a0 = (IROperand*)ad.ops().get((u32)0);
                        IROperand* a1 = (IROperand*)ad.ops().get((u32)1);
                        i64 c = (i64)0;
                        bool sub = ad.isOp(opSub);
                        if (a0.kind() == (u8)OPK_USE && ppStripExt(a0.val(), defOf) == iv && self.constValue(defOf, a1, &c))
                            {
                            _ppAtIv = true;
                            _ppOffLo = sub ? (i64)0 - c : c;
                            _ppOffHi = _ppOffLo;
                            }
                        else if (!sub && a1.kind() == (u8)OPK_USE && ppStripExt(a1.val(), defOf) == iv && self.constValue(defOf, a0, &c))
                            {
                            _ppAtIv = true;
                            _ppOffLo = c;
                            _ppOffHi = c;
                            }
                        }
                    }
                }
            // An element of a row (C's a[i][j]: the row's address an element
            // of the same type at i * C, j an element of it): one index, the
            // sum, into the array the row is in.
            Array* terms = new Array();
            terms.add((Object*)io);
            IRValue* rb = base;
            for (u32 depth = (u32)0; depth < (u32)4; depth = depth + (u32)1)
                {
                IRInsn* rd = (IRInsn*)defOf.get((Hashable*)rb);
                while (rd != (IRInsn*)0 && rd.isOp(opBitcast) && rd.ops().count() == 1
                       && ((IROperand*)rd.ops().get((u32)0)).kind() == (u8)OPK_USE)
                    {
                    rb = ((IROperand*)rd.ops().get((u32)0)).val();
                    rd = (IRInsn*)defOf.get((Hashable*)rb);
                    }
                if (rd == (IRInsn*)0 || !rd.isOp(opElementAddr) || rd.ops().count() != 2
                    || ((IROperand*)rd.ops().get((u32)0)).kind() != (u8)OPK_USE || rd.res() == (IRValue*)0
                    || !rd.res().ty().equals(d.res().ty()))
                    break;
                terms.add((Object*)rd.ops().get((u32)1));
                rb = ((IROperand*)rd.ops().get((u32)0)).val();
                }
            if (terms.count() > (u32)1)
                {
                base = rb;
                _ppAtIv = ppRowOwned(terms, iv, defOf);
                ppShapeRow();
                }
            else if (!_ppAtIv && io.kind() == (u8)OPK_USE)
                {
                _ppAtIv = ppRowOwned(terms, iv, defOf);
                ppShapeRow();
                }
            // The elements this access can touch, as bounds the call site can
            // evaluate (#219): [i + c0, i + c1] for the iteration's own, or an
            // inner loop's counter's range.
            if (terms.count() == (u32)1 && _ppAtIv && _ppOff == (i64)1)
                {
                _ppBndOk = true;
                _ppBndLoIv = true;
                _ppBndLoC = _ppOffLo;
                _ppBndHiIv = true;
                _ppBndHiC = _ppOffHi;
                }
            else if (terms.count() == (u32)1 && !_ppAtIv && io.kind() == (u8)OPK_USE)
                self.ppBoundIndex(io.val(), iv, defOf);
            }
        // Through a cast of a pointer to its element type (the C path casts
        // its untyped pointers where they are used): the array is the
        // value cast.
        IRInsn* bc = (IRInsn*)defOf.get((Hashable*)base);
        while (bc != (IRInsn*)0 && bc.isOp(opBitcast) && bc.ops().count() == 1
               && ((IROperand*)bc.ops().get((u32)0)).kind() == (u8)OPK_USE)
            {
            base = ((IROperand*)bc.ops().get((u32)0)).val();
            bc = (IRInsn*)defOf.get((Hashable*)base);
            }
        // A second load of an address the loop does not move: the first's.
        if (_ppInvSame != (Map*)0 && _ppInvSame.get((Hashable*)base) != (Object*)0)
            base = (IRValue*)_ppInvSame.get((Hashable*)base);
        _ppBase = base;
        IRInsn* bd = (IRInsn*)defOf.get((Hashable*)base);
        if (bd != (IRInsn*)0 && bd.isOp(opAddrOf) && bd.ops().count() == 1
            && ((IROperand*)bd.ops().get((u32)0)).kind() == (u8)OPK_SYM)
            _ppKey = String.withFormat("@%s", ((IROperand*)bd.ops().get((u32)0)).name().cString());
        else
            _ppKey = String.withFormat("%%%u", base.seq());
        return true;
        }

    final void ppNoteKey(IRValue* base, IRValue* addr, bool atIv, bool stored)
        {
        u32 k = (u32)$FFFFFFFF;
        for (u32 i = (u32)0; i < _ppGKeys.count() && k == (u32)$FFFFFFFF; i = i + (u32)1)
            if (((String*)_ppGKeys.get(i)).equals(_ppKey))
                k = i;
        String* pt = _ppAddrTy != (String*)0 ? _ppAddrTy : addr.ty();
        u32 es = (u32)0;
        if (IRType.isPtr(pt))
            {
            // The element: `Agg(N), ...` holds a comma inside, so the last one.
            u32 comma = (u32)$FFFFFFFF;
            for (u32 k = pt.byteLength(); k > (u32)0; k = k - (u32)1)
                if (pt.byteAt(k - (u32)1) == (u8)',')
                    {
                    comma = k - (u32)1;
                    break;
                    }
            if (comma != (u32)$FFFFFFFF)
                {
                String* et = pt.substringBytes((u32)4, comma - (u32)4);
                if (IRType.isAgg(et) && _ppModule != (IRModule*)0)
                    {
                    u32 lid = self.aeLayoutId(_ppModule, et);
                    if (lid < _ppModule.layouts().count())
                        es = ((IRLayout*)_ppModule.layouts().get(lid)).size();
                    }
                else
                    es = IRType.bytes(et);
                }
            }
        if (k == (u32)$FFFFFFFF)
            {
            _ppGKeys.add((Object*)_ppKey);
            _ppGBase.add((Object*)base);
            _ppGElem.add((Object*)Number.with(es));
            _ppGAtIv.add((Object*)Number.with(atIv ? (u32)1 : (u32)0));
            _ppGOff.add((Object*)Number.withI64(_ppOff));
            _ppGOffLo.add((Object*)Number.withI64(_ppOffLo));
            _ppGOffHi.add((Object*)Number.withI64(_ppOffHi));
            _ppGStored.add((Object*)Number.with(stored ? (u32)1 : (u32)0));
            _ppGBnd.add((Object*)Number.with(_ppBndOk ? (u32)1 : (u32)0));
            Array* lt = new Array();
            Array* ht = new Array();
            if (_ppBndOk)
                {
                self.ppAddBndTerm(lt, self.ppLoTerm(), false);
                self.ppAddBndTerm(ht, self.ppHiTerm(), true);
                }
            _ppGLoT.add((Object*)lt);
            _ppGHiT.add((Object*)ht);
            return;
            }
        // The bounds over every access: per kind (and value), the lowest low
        // and the highest high; an access with no bound leaves it unbounded.
        if (((Number*)_ppGBnd.get(k)).asU32() != (u32)0)
            {
            if (!_ppBndOk)
                _ppGBnd.set(k, (Object*)Number.with((u32)0));
            else
                {
                self.ppAddBndTerm((Array*)_ppGLoT.get(k), self.ppLoTerm(), false);
                self.ppAddBndTerm((Array*)_ppGHiT.get(k), self.ppHiTerm(), true);
                }
            }
        // Every access the iteration's own at one offset, or none is.
        if (!atIv || ((Number*)_ppGOff.get(k)).asI64() != _ppOff)
            _ppGAtIv.set(k, (Object*)Number.with((u32)0));
        // A row's elements: the range over every access (a stencil's rows
        // are the same row: one iteration's).
        else if (_ppOff != (i64)1)
            {
            if (_ppOffLo < ((Number*)_ppGOffLo.get(k)).asI64())
                _ppGOffLo.set(k, (Object*)Number.withI64(_ppOffLo));
            if (_ppOffHi > ((Number*)_ppGOffHi.get(k)).asI64())
                _ppGOffHi.set(k, (Object*)Number.withI64(_ppOffHi));
            }
        else if (((Number*)_ppGOffLo.get(k)).asI64() != _ppOffLo)
            _ppGAtIv.set(k, (Object*)Number.with((u32)0));
        if (stored)
            _ppGStored.set(k, (Object*)Number.with((u32)1));
        if (((Number*)_ppGElem.get(k)).asU32() != es)
            _ppGElem.set(k, (Object*)Number.with((u32)0));
        }

    // A function the C++ path took from its read build (libc++'s parallel
    // algorithms as plain loops) has a twin, `<name>_xclib`: clang's own
    // version, with libc++'s parallel backend. Where no block was made of
    // the function (or no loop was lifted at all, `outlined` false), its
    // body becomes a call of the twin, so a parallel algorithm xcc cannot
    // lift keeps the library's parallelism. A module without such a symbol
    // (every xc and C one) is left as it is, after one look at its symbols.
    final void libFallback(IRModule* m, bool outlined)
        {
        Map* twins = (Map*)0;
        for (u32 i = 0; i < m.syms().count(); i = i + 1)
            {
            IRSymbol* sy = (IRSymbol*)m.syms().get(i);
            if (sy.name().hasSuffix(String.withCString("_xclib")))
                {
                if (twins == (Map*)0)
                    twins = new Map();
                twins.set((Hashable*)sy.name().substringBytes(0, sy.name().byteLength() - 6), (Object*)sy);
                }
            }
        if (twins == (Map*)0)
            return;
        for (u32 f = 0; f < m.funcs().count(); f = f + 1)
            {
            IRFunc* fn = (IRFunc*)m.funcs().get(f);
            IRSymbol* twin = (IRSymbol*)twins.get((Hashable*)fn.name());
            if (twin == (IRSymbol*)0 || fn.blocks().count() == 0)
                continue;
            if (outlined && self.libMadeBlock(fn))
                continue;
            // The body: the twin's result for the same arguments.
            u32 np = fn.params().count();
            IRValue* mem = np > 0 ? (IRValue*)fn.params().get(np - 1) : (IRValue*)0;
            if (mem == (IRValue*)0 || !IRType.is(mem.ty(), tyMem))
                continue;
            IRBlock* b = new IRBlock(String.withCString("bb_entry"));
            IRInsn* c = IRInsn.with(String.withCString("Call"));
            c.setCc(String.withCString("CallConv::Standard"));
            c.add(IROperand.sym(twin.name()));
            for (u32 p = 0; p + 1 < np; p = p + 1)
                c.add(IROperand.useVal((IRValue*)fn.params().get(p)));
            c.add(IROperand.useVal(mem));
            IRValue* r = (IRValue*)0;
            if (!IRType.is(fn.ret(), tyVoid))
                {
                r = new IRValue(fn.ret());
                c.setRes(r);
                }
            IRValue* mo = new IRValue(String.withCString("Mem"));
            c.setMemRes(mo);
            b.add(c);
            IRInsn* ret = IRInsn.with(String.withCString("Return"));
            if (r != (IRValue*)0)
                ret.add(IROperand.useVal(r));
            ret.add(IROperand.useVal(mo));
            b.setTerm(ret);
            Array* only = new Array();
            only.add((Object*)b);
            fn.setBlocks(only);
            }
        }

    // Whether the outliner made a block in fn: a call of ParFnChunk$make.
    final bool libMadeBlock(IRFunc* fn)
        {
        for (u32 b = 0; b < fn.blocks().count(); b = b + 1)
            {
            IRBlock* blk = (IRBlock*)fn.blocks().get(b);
            for (u32 i = 0; i < blk.insns().count(); i = i + 1)
                {
                IRInsn* n = (IRInsn*)blk.insns().get(i);
                if (n.isOp(opCall) && n.ops().count() > 0
                    && ((IROperand*)n.ops().get(0)).kind() == (u8)OPK_SYM
                    && ((IROperand*)n.ops().get(0)).name().equals(String.withCString("ParFnChunk$make")))
                    return true;
                }
            }
        return false;
        }

    // An integer element's width in bytes, or 0.
    static i64 ppIntBytes(String* t)
        {
        if (IRType.is(t, tyU8) || IRType.is(t, tyI8))
            return (i64)1;
        if (IRType.is(t, tyU16) || IRType.is(t, tyI16))
            return (i64)2;
        if (IRType.is(t, tyU32) || IRType.is(t, tyI32))
            return (i64)4;
        if (IRType.is(t, tyU64) || IRType.is(t, tyI64))
            return (i64)8;
        return (i64)0;
        }

    // The array reductions of L (#143): a store h[k] = h[k] op x, k not the
    // induction variable (an index read from data), op one of + | & ^ on an
    // integer element, x not read from h[k], h a global of a size known here.
    // Each chunk then updates a private copy of h, and the copies are folded
    // into h when the block ends. Fills the _ppHist arrays; ppParMemoryOk
    // refuses the loop if it touches such an h in any other way.
    final void ppFindHist(LRCLoop* L, IRValue* iv, Map* defOf)
        {
        _ppHistSt = new Array();
        _ppHistLd = new Array();
        _ppHistBase = new Array();
        _ppHistKey = new Array();
        _ppHistCode = new Array();
        if (_ppModule == (IRModule*)0)
            return;
        Array* body = L.body();
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)body.get(b);
            for (u32 i = (u32)0; i < blk.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)blk.insns().get(i);
                if (!n.isOp(opStore) || n.ops().count() != 3)
                    continue;
                IROperand* ao = (IROperand*)n.ops().get((u32)0);
                IROperand* vo = (IROperand*)n.ops().get((u32)1);
                IROperand* mo = (IROperand*)n.ops().get((u32)2);
                if (ao.kind() != (u8)OPK_USE || vo.kind() != (u8)OPK_USE || mo.kind() != (u8)OPK_USE)
                    continue;
                if (!ppAddrKey(ao.val(), iv, defOf) || _ppAtIv || !_ppKey.hasPrefix(String.withCString("@")))
                    continue;
                String* key = _ppKey;
                IRValue* base = _ppBase;
                // A min or max: if (x < h[k]) h[k] = x; and its kin.
                IRInsn* mmLd = ppHistMinMax(blk, n, ao, vo, mo, body, defOf);
                if (mmLd != (IRInsn*)0)
                    {
                    ppHistAdd(n, mmLd, base, key, _ppMmOp, ppIntBytes(vo.val().ty()));
                    continue;
                    }
                // The value: the one operator over the element's old value
                // and something not read from it.
                IRInsn* d = (IRInsn*)defOf.get((Hashable*)vo.val());
                // A narrow element is updated in C's int and cut back
                // (h[k] |= x on bytes: Trunc(Or(ZExt(h[k]), x))); + | & ^
                // give the same low bits either way.
                if (d != (IRInsn*)0 && d.isOp(opTrunc) && d.ops().count() == 1
                    && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
                    d = (IRInsn*)defOf.get((Hashable*)((IROperand*)d.ops().get((u32)0)).val());
                if (d == (IRInsn*)0 || d.ops().count() != (u32)2 || d.res() == (IRValue*)0)
                    continue;
                u32 opc = d.isOp(opAdd) ? 1 : d.isOp(opOr) ? 2
                        : d.isOp(opAnd) ? 3 : d.isOp(opXor) ? 4 : 0;
                i64 w = ppIntBytes(vo.val().ty());
                if (opc == (u32)0 || w == (i64)0 || ppIntBytes(d.res().ty()) < w)
                    continue;
                IRInsn* ld = (IRInsn*)0;
                IROperand* other = (IROperand*)0;
                for (u32 k = (u32)0; k < (u32)2 && ld == (IRInsn*)0; k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)d.ops().get(k);
                    if (o.kind() != (u8)OPK_USE)
                        continue;
                    IRInsn* od = (IRInsn*)defOf.get((Hashable*)o.val());
                    // Through a widening, and a mask that keeps every bit of
                    // the element (narrowed byte arithmetic: And(h[k], #255)).
                    for (u32 g = (u32)0; g < (u32)4 && od != (IRInsn*)0; g = g + (u32)1)
                        {
                        IROperand* next = (IROperand*)0;
                        if ((od.isOp(opZExt) || od.isOp(opSExt))
                            && od.ops().count() == (u32)1)
                            next = (IROperand*)od.ops().get((u32)0);
                        else if (od.isOp(opAnd) && od.ops().count() == 2)
                            {
                            i64 full = w >= (i64)8 ? (i64)-1 : ((i64)1 << (w * (i64)8)) - (i64)1;
                            for (u32 j = (u32)0; j < (u32)2 && next == (IROperand*)0; j = j + (u32)1)
                                {
                                i64 mk = (i64)0;
                                if (self.constValue(defOf, (IROperand*)od.ops().get(j), &mk) && (mk & full) == full)
                                    next = (IROperand*)od.ops().get((u32)1 - j);
                                }
                            }
                        if (next == (IROperand*)0 || next.kind() != (u8)OPK_USE)
                            break;
                        od = (IRInsn*)defOf.get((Hashable*)next.val());
                        }
                    if (od != (IRInsn*)0 && od.isOp(opLoad) && od.ops().count() >= 1
                        && ((IROperand*)od.ops().get((u32)0)).kind() == (u8)OPK_USE
                        && ((IROperand*)od.ops().get((u32)0)).val() == ao.val())
                        {
                        ld = od;
                        other = (IROperand*)d.ops().get((u32)1 - k);
                        }
                    }
                if (ld == (IRInsn*)0 || !self.hasBlock(body, (IRBlock*)_ppDefBlk.get((Hashable*)ld.res())))
                    continue;
                if (other.kind() == (u8)OPK_USE && ppDependsOn(other.val(), ld.res(), defOf, (u32)0))
                    continue;
                // Nothing but loads between the load and the store.
                IRValue* mv = mo.val();
                bool clear = false;
                for (u32 g = (u32)0; g < (u32)32 && !clear; g = g + (u32)1)
                    {
                    if (mv == ld.memRes() || (ld.memRes() == (IRValue*)0 && ld.ops().count() > (u32)1
                        && ((IROperand*)ld.ops().get((u32)1)).kind() == (u8)OPK_USE && mv == ((IROperand*)ld.ops().get((u32)1)).val()))
                        {
                        clear = true;
                        break;
                        }
                    IRInsn* md = (IRInsn*)0;
                    for (u32 q = (u32)0; q < blk.insns().count() && md == (IRInsn*)0; q = q + (u32)1)
                        if (((IRInsn*)blk.insns().get(q)).memRes() == mv)
                            md = (IRInsn*)blk.insns().get(q);
                    if (md == (IRInsn*)0 || !md.isOp(opLoad) || md.ops().count() < 2
                        || ((IROperand*)md.ops().get((u32)1)).kind() != (u8)OPK_USE)
                        break;
                    mv = ((IROperand*)md.ops().get((u32)1)).val();
                    }
                if (!clear)
                    continue;
                ppHistAdd(n, ld, base, key, opc, w);
                }
            }
        }

    // One array reduction found by ppFindHist: the store n, its load ld, the
    // array's base and key, the operator's code (1 + 2 | 3 & 4 ^, 5 unsigned
    // min, 6 unsigned max, 7 signed min, 8 signed max) and the element's
    // width. Left out when the array's size is not known here or when a
    // second update of the same array turns up.
    final void ppHistAdd(IRInsn* n, IRInsn* ld, IRValue* base, String* key, u32 opc, i64 w)
        {
        if (w == (i64)0)
            return;
        // The array's size, from its global.
        IRSymbol* g = self.symNamed(_ppModule, key.substringFromByte((u32)1));
        String* gt = g != (IRSymbol*)0 ? g.globalTy() : (String*)0;
        i64 size = (i64)0;
        if (gt != (String*)0 && IRType.isAgg(gt))
            {
            u32 lid = self.aeLayoutId(_ppModule, gt);
            if (lid < _ppModule.layouts().count())
                size = (i64)((IRLayout*)_ppModule.layouts().get(lid)).size();
            }
        if (size <= (i64)0 || size % w != (i64)0)
            return;
        bool dupKey = false;
        for (u32 h = (u32)0; h < _ppHistKey.count(); h = h + (u32)1)
            dupKey = dupKey || ((String*)_ppHistKey.get(h)).equals(key);
        if (dupKey)
            {
            // Two updates of one array: left to the general rules.
            return;
            }
        _ppHistSt.add((Object*)n);
        _ppHistLd.add((Object*)ld);
        _ppHistBase.add((Object*)base);
        _ppHistKey.add((Object*)key);
        _ppHistCode.add((Object*)Number.with((size << (i64)8) | ((i64)opc << (i64)4) | w));
        }

    // A min or max update (#143): the store n of x to h[k] is the only thing
    // in its block, which one block of the loop reaches by a CondBranch on
    // a comparison of x with a load of h[k] (that load's memory the store's,
    // so nothing comes between), either way round and on either edge, the
    // two compared as they are or both widened alike (C compares bytes in
    // int: both zero-extended is unsigned, both sign-extended signed). The
    // load, with _ppMmOp the code (5-8); null when n is not one.
    final IRValue* ppMmStrip(IROperand* o, Map* defOf, u32* ext)
        {
        *ext = (u32)0;
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
            return (IRValue*)0;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
        // A zero-extension masked with all of the narrow value's bits
        // (And(ZExt(v), #255) for a byte) is still that zero-extension.
        if (d != (IRInsn*)0 && d.isOp(opAnd) && d.ops().count() == (u32)2)
            {
            for (u32 j = (u32)0; j < (u32)2; j = j + (u32)1)
                {
                i64 mk = (i64)0;
                IROperand* zo = (IROperand*)d.ops().get((u32)1 - j);
                IRInsn* z = zo.kind() == (u8)OPK_USE ? (IRInsn*)defOf.get((Hashable*)zo.val()) : (IRInsn*)0;
                if (z == (IRInsn*)0 || !z.isOp(opZExt) || z.ops().count() != (u32)1
                    || ((IROperand*)z.ops().get((u32)0)).kind() != (u8)OPK_USE
                    || !self.constValue(defOf, (IROperand*)d.ops().get(j), &mk))
                    continue;
                i64 w = ppIntBytes(((IROperand*)z.ops().get((u32)0)).val().ty());
                if (w > (i64)0 && w < (i64)8 && mk == ((i64)1 << (w * (i64)8)) - (i64)1)
                    {
                    d = z;
                    break;
                    }
                }
            }
        if (d != (IRInsn*)0 && (d.isOp(opZExt) || d.isOp(opSExt)) && d.ops().count() == (u32)1
            && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            {
            *ext = d.isOp(opZExt) ? (u32)1 : (u32)2;
            return ((IROperand*)d.ops().get((u32)0)).val();
            }
        return o.val();
        }
    // Two operands the same value: one value, one constant, or the same pure
    // operation (a widening, an element address, an address of a global)
    // over operands the same in turn.
    final bool ppMmSame(IROperand* p, IROperand* q, Map* defOf, u32 depth)
        {
        if (p.kind() != q.kind())
            return false;
        if (p.kind() == (u8)OPK_IMMI)
            return p.imm() == q.imm();
        if (p.kind() == (u8)OPK_SYM)
            return p.name() != (String*)0 && q.name() != (String*)0 && p.name().equals(q.name());
        if (p.kind() != (u8)OPK_USE || p.val() == (IRValue*)0 || q.val() == (IRValue*)0)
            return false;
        if (p.val() == q.val())
            return true;
        if (depth >= (u32)4)
            return false;
        IRInsn* a = (IRInsn*)defOf.get((Hashable*)p.val());
        IRInsn* b = (IRInsn*)defOf.get((Hashable*)q.val());
        if (a == (IRInsn*)0 || b == (IRInsn*)0 || a.opc() != b.opc() || a.ops().count() != b.ops().count()
            || !(a.isOp(opZExt) || a.isOp(opSExt) || a.isOp(opTrunc) || a.isOp(opElementAddr) || a.isOp(opAddrOf) || a.isOp(opConst)
                 || a.isOp(opLoad) || a.isOp(opAdd) || a.isOp(opSub) || a.isOp(opMul) || a.isOp(opAnd) || a.isOp(opOr)
                 || a.isOp(opXor) || a.isOp(opShl) || a.isOp(opLShr) || a.isOp(opAShr)))
            return false;
        // Two loads of one address with only loads between them (the C path
        // reloads key[i] for the store before values are merged).
        if (a.isOp(opLoad))
            {
            if (a.ops().count() < (u32)2 || b.ops().count() < (u32)2
                || !ppMmSame((IROperand*)a.ops().get((u32)0), (IROperand*)b.ops().get((u32)0), defOf, depth + (u32)1))
                return false;
            return ppMmLoadsBetween(a, b) || ppMmLoadsBetween(b, a);
            }
        if (!a.res().ty().equals(b.res().ty()))
            return false;
        for (u32 k = (u32)0; k < a.ops().count(); k = k + (u32)1)
            if (!ppMmSame((IROperand*)a.ops().get(k), (IROperand*)b.ops().get(k), defOf, depth + (u32)1))
                return false;
        return true;
        }
    // Whether memory mv is `from`, or comes from it through loads only.
    final bool ppMmMemFrom(IRValue* mv, IRValue* from)
        {
        for (u32 g = (u32)0; g < (u32)16; g = g + (u32)1)
            {
            if (mv == from)
                return true;
            IRInsn* md = (IRInsn*)0;
            for (u32 bi = (u32)0; _ppBodyMm != (Array*)0 && bi < _ppBodyMm.count() && md == (IRInsn*)0; bi = bi + (u32)1)
                {
                IRBlock* bb = (IRBlock*)_ppBodyMm.get(bi);
                for (u32 q = (u32)0; q < bb.insns().count() && md == (IRInsn*)0; q = q + (u32)1)
                    if (((IRInsn*)bb.insns().get(q)).memRes() == mv)
                        md = (IRInsn*)bb.insns().get(q);
                }
            if (md == (IRInsn*)0 || !md.isOp(opLoad) || md.ops().count() < (u32)2
                || ((IROperand*)md.ops().get((u32)1)).kind() != (u8)OPK_USE)
                return false;
            mv = ((IROperand*)md.ops().get((u32)1)).val();
            }
        return false;
        }
    // Whether the memory b reads comes from a's own load through loads only.
    final bool ppMmLoadsBetween(IRInsn* a, IRInsn* b)
        {
        IROperand* mo = (IROperand*)b.ops().get((u32)1);
        if (mo.kind() != (u8)OPK_USE)
            return false;
        IRValue* mv = mo.val();
        IRValue* start = ((IROperand*)a.ops().get((u32)1)).kind() == (u8)OPK_USE ? ((IROperand*)a.ops().get((u32)1)).val() : (IRValue*)0;
        for (u32 g = (u32)0; g < (u32)16; g = g + (u32)1)
            {
            if (mv == a.memRes() || mv == start)
                return true;
            IRInsn* md = (IRInsn*)0;
            for (u32 bi = (u32)0; _ppBodyMm != (Array*)0 && bi < _ppBodyMm.count() && md == (IRInsn*)0; bi = bi + (u32)1)
                {
                IRBlock* bb = (IRBlock*)_ppBodyMm.get(bi);
                for (u32 q = (u32)0; q < bb.insns().count() && md == (IRInsn*)0; q = q + (u32)1)
                    if (((IRInsn*)bb.insns().get(q)).memRes() == mv)
                        md = (IRInsn*)bb.insns().get(q);
                }
            if (md == (IRInsn*)0 || !md.isOp(opLoad) || md.ops().count() < (u32)2
                || ((IROperand*)md.ops().get((u32)1)).kind() != (u8)OPK_USE)
                return false;
            mv = ((IROperand*)md.ops().get((u32)1)).val();
            }
        return false;
        }
    final IRInsn* ppHistMinMax(IRBlock* blk, IRInsn* n, IROperand* ao, IROperand* vo, IROperand* mo, Array* body, Map* defOf)
        {
        if (blk.term() == (IRInsn*)0 || !blk.term().isOp(opBranch) || blk.phis().count() != (u32)0)
            return (IRInsn*)0;
        // Beside the store, only pure values (the C path recomputes the
        // element's address in the store's block before values are merged).
        for (u32 q = (u32)0; q < blk.insns().count(); q = q + (u32)1)
            {
            IRInsn* e = (IRInsn*)blk.insns().get(q);
            if (e != n && (self.mayWriteMemory(e.opc()) || e.isOp(opLoadVolatile) || e.isOp(opCall)))
                return (IRInsn*)0;
            }
        _ppBodyMm = body;
        IRBlock* P = (IRBlock*)0;
        u32 into = (u32)0;
        bool onTrue = false;
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            IRBlock* q = (IRBlock*)body.get(b);
            IRInsn* t = q.term();
            if (t == (IRInsn*)0)
                continue;
            for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)t.ops().get(k);
                if (o.kind() == (u8)OPK_BLOCK && o.blk() == blk)
                    {
                    into = into + (u32)1;
                    P = q;
                    onTrue = k == (u32)1;
                    }
                }
            }
        if (into != (u32)1 || P == (IRBlock*)0 || !P.term().isOp(opCondBranch) || P.term().ops().count() != (u32)3)
            return (IRInsn*)0;
        IROperand* co = (IROperand*)P.term().ops().get((u32)0);
        IRInsn* cmp = co.kind() == (u8)OPK_USE ? (IRInsn*)defOf.get((Hashable*)co.val()) : (IRInsn*)0;
        if (cmp == (IRInsn*)0 || !cmp.isOp(opICmp) || cmp.ops().count() != (u32)2 || cmp.pred() == (String*)0)
            return (IRInsn*)0;
        u32 ea = (u32)0;
        u32 eb = (u32)0;
        IRValue* a = ppMmStrip((IROperand*)cmp.ops().get((u32)0), defOf, &ea);
        IRValue* b2 = ppMmStrip((IROperand*)cmp.ops().get((u32)1), defOf, &eb);
        if (a == (IRValue*)0 || b2 == (IRValue*)0 || ea != eb)
            return (IRInsn*)0;
        IRValue* x = vo.val();
        bool xLeft = ppMmSame(IROperand.useVal(a), vo, defOf, (u32)0);
        IRValue* hv = xLeft ? b2 : a;
        if (!xLeft && !ppMmSame(IROperand.useVal(b2), vo, defOf, (u32)0))
            return (IRInsn*)0;
        IRInsn* ld = (IRInsn*)defOf.get((Hashable*)hv);
        if (ld == (IRInsn*)0 || !ld.isOp(opLoad) || ld.ops().count() < (u32)1 || ld.memRes() == (IRValue*)0
            || !ppMmSame((IROperand*)ld.ops().get((u32)0), ao, defOf, (u32)0)
            || !ppMmMemFrom(mo.val(), ld.memRes()) || !self.hasBlock(body, (IRBlock*)_ppDefBlk.get((Hashable*)ld.res())))
            return (IRInsn*)0;
        if (ppDependsOn(x, ld.res(), defOf, (u32)0))
            return (IRInsn*)0;
        String* pr = cmp.pred();
        if (pr.byteLength() != (u32)3 || (pr.byteAt((u32)0) != (u8)'S' && pr.byteAt((u32)0) != (u8)'U'))
            return (IRInsn*)0;
        bool sgn = ea == (u32)2 || (ea == (u32)0 && pr.byteAt((u32)0) == (u8)'S');
        // x < h (or <=) taken to the store is a min; x > h (or >=) a max.
        bool less = pr.byteAt((u32)1) == (u8)'L';
        if (!xLeft) less = !less;
        if (!onTrue) less = !less;
        _ppMmOp = (u32)5 + (less ? (u32)0 : (u32)1) + (sgn ? (u32)2 : (u32)0);
        return ld;
        }

    final bool ppParMemoryOk(IRFunc* fn, LRCLoop* L, IRValue* iv, Map* defOf, Map* defBlk)
        {
        _ppDefBlk = defBlk;
        _ppGKeys = new Array();
        _ppGBase = new Array();
        _ppGElem = new Array();
        _ppGAtIv = new Array();
        _ppGOff = new Array();
        _ppGOffLo = new Array();
        _ppGOffHi = new Array();
        _ppGStored = new Array();
        _ppPairA = new Array();
        _ppPairB = new Array();
        _ppSpanA = new Array();
        _ppSpanB = new Array();
        _ppRangeA = new Array();
        _ppRangeB = new Array();
        _ppVecA = new Array();
        _ppVecB = new Array();
        _ppVecObj = new Array();
        _ppGBnd = new Array();
        _ppGLoT = new Array();
        _ppGHiT = new Array();
        _ppInvLoads = new Array();
        _ppInvSame = new Map();
        Array* body = L.body();
        self.ppFindHist(L, iv, defOf);
        _ppBodyBlocks = body;
        _ppFn = fn;
        for (u32 b = (u32)0; b < body.count(); b = b + (u32)1)
            {
            IRBlock* blk = (IRBlock*)body.get(b);
            for (u32 i = (u32)0; i < blk.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)blk.insns().get(i);
                u16 oc = n.opc();
                bool st = oc == opStore;
                if (_ppHistSt.indexOf((Object*)n) != (u32)$FFFFFFFF || _ppHistLd.indexOf((Object*)n) != (u32)$FFFFFFFF)
                    continue;
                // A class's one-time initialisation, which the loop may run:
                // its flag and its run are the runtime's, thread-safe, and
                // touch nothing of the loop's.
                if (oc == opCall && n.ops().count() > 0
                    && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_SYM
                    && ((IROperand*)n.ops().get((u32)0)).name().equals(String.withCString("_xtc_sinit_run")))
                    continue;
                // A call to a function that touches no memory (a C helper such
                // as perlin's fade, which C does not let the first inlining
                // take): each iteration's call is its own.
                if (oc == opCall && n.ops().count() > 0
                    && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_SYM
                    && ppPureFn(((IROperand*)n.ops().get((u32)0)).name(), (u32)0))
                    continue;
                // A 16-bit float's conversion (FloatPack.xc): it reads only
                // its arguments, whatever locals it works through.
                if (oc == opCall && n.ops().count() > 0
                    && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_SYM
                    && ((IROperand*)n.ops().get((u32)0)).name().hasPrefix(String.withCString("_xt_fpk_")))
                    continue;
                if (st || oc == opLoad)
                    {
                    IRValue* addr = ((IROperand*)n.ops().get((u32)0)).val();
                    if (!ppAddrKey(addr, iv, defOf))
                        return ppNo("an address it reads or writes that cannot be followed to an array");
                    if (!st && _ppKey.hasPrefix(String.withCString("@__sinit_")))
                        continue;
                    // A field read each pass from an address the loop does
                    // not move (a std::vector's begin, reloaded because a
                    // store might reach it): read where no store of the loop
                    // reaches it, which the guard checks (ppOverlapGuard).
                    if (!st && !_ppAtIv && !_ppKey.hasPrefix(String.withCString("@"))
                        && self.ppScalarLoad(n.res().ty())
                        && ppInvariant(addr, L, defOf, defBlk, (u32)0) && !self.ppHasCall(L))
                        {
                        // The same address read again (clang reloads a
                        // vector's begin after each store that might reach
                        // it): one value at the call site, so the loop's one
                        // array is one array of the block, not two that the
                        // block must keep apart (#258).
                        for (u32 q = (u32)0; q < _ppInvLoads.count(); q = q + (u32)1)
                            {
                            IRInsn* e = (IRInsn*)_ppInvLoads.get(q);
                            if (_ppInvSame.get((Hashable*)e.res()) == (Object*)0 && e.res().ty().equals(n.res().ty())
                                && self.ppSameAddr(((IROperand*)e.ops().get((u32)0)).val(), addr, defOf, (u32)0))
                                {
                                _ppInvSame.set((Hashable*)n.res(), (Object*)e.res());
                                break;
                                }
                            }
                        _ppInvLoads.add((Object*)n);
                        continue;
                        }
                    // An array reduction's array is touched by its update only.
                    for (u32 h = (u32)0; h < _ppHistKey.count(); h = h + (u32)1)
                        if (((String*)_ppHistKey.get(h)).equals(_ppKey))
                            return ppNo("an array updated through a data index, also read or written another way");
                    if (st && !_ppAtIv)
                        return ppNo("a store not at [i]");
                    ppNoteKey(_ppBase, addr, _ppAtIv, st);
                    }
                else if (self.mayWriteMemory(oc) || (oc == opLoad || oc == opLoadVolatile))
                    {
                    String* what = String.withString(n.op());
                    if (oc == opCall && n.ops().count() > 0
                        && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_SYM)
                        what = String.withFormat("a call to %s", ((IROperand*)n.ops().get((u32)0)).name().cString());
                    return ppNo(String.withFormat("memory touched by %s", what.cString()).cString());
                    }
                }
            }
        for (u32 s = (u32)0; s < _ppGKeys.count(); s = s + (u32)1)
            {
            if (((Number*)_ppGStored.get(s)).asU32() == (u32)0)
                continue;
            String* sk = (String*)_ppGKeys.get(s);
            // A stored array is read only at [i].
            if (((Number*)_ppGAtIv.get(s)).asU32() == (u32)0)
                return ppNo("a stored array read away from [i]");
            for (u32 x = (u32)0; x < _ppGKeys.count(); x = x + (u32)1)
                {
                if (x == s)
                    continue;
                String* xk = (String*)_ppGKeys.get(x);
                // Two globals are two arrays.
                if (sk.hasPrefix(String.withCString("@")) && xk.hasPrefix(String.withCString("@")))
                    continue;
                // A pair stored-and-other once (two stored arrays: once).
                if (((Number*)_ppGStored.get(x)).asU32() != (u32)0 && x < s)
                    continue;
                // Otherwise they may be one array: checked at run time, which
                // needs both touched only at [i], their element sizes known
                // and their bases from outside the loop.
                if (((Number*)_ppGAtIv.get(x)).asU32() == (u32)0)
                    {
                    // A read-only array read anywhere (nbody's px[j], a
                    // table lookup) beside a stored pointer: the block runs
                    // where the two lie in different heap blocks, which the
                    // runtime tells by their blocks' ends (ppOverlapGuard).
                    // Both pointers from outside the loop, neither a global.
                    bool apart = ((Number*)_ppGStored.get(x)).asU32() == (u32)0
                                 && !sk.hasPrefix(String.withCString("@")) && !xk.hasPrefix(String.withCString("@"));
                    for (u32 w = (u32)0; w < (u32)2 && apart; w = w + (u32)1)
                        {
                        IRValue* gb = (IRValue*)_ppGBase.get(w == (u32)0 ? s : x);
                        IRBlock* db = (IRBlock*)defBlk.get((Hashable*)gb);
                        if (db != (IRBlock*)0 && self.hasBlock(body, db) && !self.ppInvLoaded(gb, L, defOf, defBlk))
                            apart = false;
                        }
                    // Every access to it bounded (an inner loop's counter up
                    // to the iteration, a constant range): the bytes it can
                    // reach are known at the call site, so the two are
                    // compared by range, which needs no allocator (#219).
                    if (apart && ((Number*)_ppGBnd.get(x)).asU32() != (u32)0
                        && ((Number*)_ppGElem.get(s)).asU32() != (u32)0 && ((Number*)_ppGElem.get(x)).asU32() != (u32)0)
                        {
                        _ppRangeA.add((Object*)Number.with(s));
                        _ppRangeB.add((Object*)Number.with(x));
                        continue;
                        }
                    if (!apart)
                        return ppNo("an array that may overlap a stored one, read away from [i]");
                    // A std::vector's begin (the reader's vecBegin load, from
                    // an object the loop does not define): the call site
                    // takes [begin, end) from the object, checked (#705).
                    IRValue* vobj = self.ppVectorObject((IRValue*)_ppGBase.get(x), defOf, defBlk, body);
                    if (vobj != (IRValue*)0 && ((Number*)_ppGElem.get(s)).asU32() != (u32)0
                        && ((Number*)_ppGElem.get(x)).asU32() != (u32)0)
                        {
                        _ppVecA.add((Object*)Number.with(s));
                        _ppVecB.add((Object*)Number.with(x));
                        _ppVecObj.add((Object*)vobj);
                        continue;
                        }
                    _ppSpanA.add((Object*)Number.with(s));
                    _ppSpanB.add((Object*)Number.with(x));
                    continue;
                    }
                // (The run-time check compares the elements each touches,
                // k * lo + c0 up to k * (hi - 1) + c1: ppRangeOf.)
                if (((Number*)_ppGElem.get(s)).asU32() == (u32)0 || ((Number*)_ppGElem.get(x)).asU32() == (u32)0)
                    return ppNo("an array of an element whose size is not known");
                for (u32 w = (u32)0; w < (u32)2; w = w + (u32)1)
                    {
                    u32 idx = w == (u32)0 ? s : x;
                    if (((String*)_ppGKeys.get(idx)).hasPrefix(String.withCString("@")))
                        continue;
                    IRValue* gb = (IRValue*)_ppGBase.get(idx);
                    IRBlock* db = (IRBlock*)defBlk.get((Hashable*)gb);
                    if (db != (IRBlock*)0 && self.hasBlock(body, db) && !self.ppInvLoaded(gb, L, defOf, defBlk))
                        return ppNo("a pointer computed in the loop");
                    }
                _ppPairA.add((Object*)Number.with(s));
                _ppPairB.add((Object*)Number.with(x));
                }
            }
        return true;
        }

    // Whether a loop nested in L runs a number of times that depends on L's
    // induction variable: its bound does (`for j in 0..i`) or its start does
    // (`for j in i..n`). Rows of unequal work.
    final bool ppTriangular(IRFunc* fn, LRCLoop* L, Array* loops)
        {
        Map* defOf = self.defMapAll(fn);
        IRInsn* oiv = (IRInsn*)0;
        for (u32 i = (u32)0; i < L.header().phis().count() && oiv == (IRInsn*)0; i = i + (u32)1)
            {
            IRInsn* phi = (IRInsn*)L.header().phis().get(i);
            if (phi.res() != (IRValue*)0 && !ppIsMem(phi.res()))
                oiv = phi;      // the first value phi: the induction variable, as the verdict found it
            }
        if (oiv == (IRInsn*)0)
            return false;
        for (u32 j = (u32)0; j < loops.count(); j = j + (u32)1)
            {
            LRCLoop* M = (LRCLoop*)loops.get(j);
            if (M == L || M.header() == L.header() || !self.hasBlock(L.body(), M.header()))
                continue;
            IRInsn* t = M.header().term();
            if (t == (IRInsn*)0 || !t.isOp(opCondBranch))
                continue;
            IRInsn* cmp = (IRInsn*)defOf.get((Hashable*)((IROperand*)t.ops().get((u32)0)).val());
            if (cmp == (IRInsn*)0 || !cmp.isOp(opICmp))
                continue;
            for (u32 k = (u32)0; k < cmp.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)cmp.ops().get(k);
                if (o.kind() == (u8)OPK_USE && ppDependsOn(o.val(), oiv.res(), defOf, (u32)0))
                    {
                    // The inner loop's own variable: triangular when it STARTS
                    // from the outer one (`for j in i..n`); its bound otherwise.
                    IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
                    if (d != (IRInsn*)0 && d.isOp(opPhi) &&
                        M.header().phis().indexOf((Object*)d) != (u32)$FFFFFFFF)
                        {
                        IRValue* start = ppPhiIn(d, M, false);
                        if (start != (IRValue*)0 && ppDependsOn(start, oiv.res(), defOf, (u32)0))
                            return true;
                        continue;
                        }
                    return true;
                    }
                }
            }
        return false;
        }

    // The loop's position: its header's first located instruction, else the
    // preheader's branch into it.
    final IRInsn* ppFirstDbg(LRCLoop* L)
        {
        IRBlock* H = L.header();
        for (u32 i = (u32)0; i < H.insns().count(); i = i + (u32)1)
            if (((IRInsn*)H.insns().get(i)).hasDbg())
                return (IRInsn*)H.insns().get(i);
        if (H.term() != 0 && H.term().hasDbg())
            return H.term();
        if (L.pre() != (IRBlock*)0 && L.pre().term() != 0 && L.pre().term().hasDbg())
            return L.pre().term();
        return (IRInsn*)0;
        }

    // A phi's value on the edge from one of `from` (true: inside the loop) or
    // from outside it (false).
    final IRValue* ppPhiIn(IRInsn* phi, LRCLoop* L, bool inside)
        {
        IRValue* v = (IRValue*)0;
        for (u32 k = (u32)0; k + (u32)1 < phi.ops().count(); k = k + (u32)2)
            {
            IROperand* b = (IROperand*)phi.ops().get(k);
            IROperand* o = (IROperand*)phi.ops().get(k + (u32)1);
            if (b.kind() != (u8)OPK_BLOCK || o.kind() != (u8)OPK_USE)
                continue;
            if (hasBlock(L.body(), b.blk()) == inside)
                v = o.val();
            }
        return v;
        }

    final bool ppDefinedIn(Map* defBlk, IRValue* v, LRCLoop* L)
        {
        IRBlock* b = (IRBlock*)defBlk.get((Hashable*)v);
        return b != (IRBlock*)0 && self.hasBlock(L.body(), b);
        }

    // Why the loop is not a candidate, or 0 when it is. The rules follow the
    // parser's scan: a counted loop (an induction variable stepped by a
    // positive constant, tested against a bound fixed for the loop), whose
    // other carried values are integer reductions, and whose stores are to
    // array elements.
    final String* ppVerdict(IRFunc* fn, LRCLoop* L)
        {
        if (L.pre() == (IRBlock*)0)
            return String.withCString("no single entry");
        if (ppHandlerIn(L))
            return String.withCString("an exception may be caught inside it");
        Map* defOf = self.defMapAll(fn);
        Map* defBlk = self.defBlockMap(fn);
        IRBlock* H = L.header();
        // The exit test: the header ends in a CondBranch on an ICmp.
        IRInsn* t = H.term();
        if (t == (IRInsn*)0 || !t.isOp(opCondBranch))
            return String.withCString("the loop is not tested at its top");
        IRValue* cv = ((IROperand*)t.ops().get((u32)0)).val();
        IRInsn* cmp = cv != (IRValue*)0 ? (IRInsn*)defOf.get((Hashable*)cv) : (IRInsn*)0;
        if (cmp == (IRInsn*)0 || !cmp.isOp(opICmp))
            return String.withCString("no integer exit test");
        // The induction variable: a header phi stepped by a positive constant.
        IRInsn* iv = (IRInsn*)0;
        u32 reductions = (u32)0;
        for (u32 i = (u32)0; i < H.phis().count(); i = i + (u32)1)
            {
            IRInsn* phi = (IRInsn*)H.phis().get(i);
            if (phi.res() == (IRValue*)0 || phi.res().ty().hasPrefix(String.withCString("Mem")))
                continue;
            IRValue* nx = ppPhiIn(phi, L, true);
            IRInsn* step = nx != (IRValue*)0 ? (IRInsn*)defOf.get((Hashable*)nx) : (IRInsn*)0;
            if (step == (IRInsn*)0)
                return String.withCString("a carried value with no step");
            // The induction variable: stepped straight by a positive constant
            // and tested by the exit.
            if (iv == (IRInsn*)0 && step.isOp(opAdd) && ppStepOf(step, phi.res()) &&
                ppCmpUses(cmp, phi.res(), step.res()))
                {
                IROperand* other = (IROperand*)0;
                for (u32 k = (u32)0; k < step.ops().count(); k = k + (u32)1)
                    {
                    IROperand* o = (IROperand*)step.ops().get(k);
                    if (!(o.kind() == (u8)OPK_USE && o.val() == phi.res()))
                        other = o;
                    }
                if (other != (IROperand*)0 && ppIsPositiveConst(other, defOf))
                    {
                    iv = phi;
                    continue;
                    }
                }
            // A reduction: every path from the accumulator back to it applies
            // one operator (or none), through merge phis and inner loops'
            // phis alike — `if (c) acc += x;` and a sum over a 2-D nest.
            Set* seen = new Set();
            seen.add((Hashable*)phi.res());
            String* op = ppChainOp(nx, phi.res(), defOf, seen, (u32)0);
            if (op == (String*)0)
                return String.withCString("a carried value that is not an accumulator");
            // A float sum reassociates across the items: taken only under an
            // explicit speed goal (a C build's -fgoal=speed), and only +, as
            // the parser's scan takes it in xc.
            bool floatSum = op.equals(String.withCString("FAdd")) && optOutlineFloatSum();
            if (!floatSum && (op.equals(String.withCString("FAdd")) || op.equals(String.withCString("FMul"))))
                return String.withCString("a float reduction (only + under -fgoal=speed)");
            if (!floatSum && !(op.equals(String.withCString("Add")) || op.equals(String.withCString("Mul")) ||
                  op.equals(String.withCString("And")) || op.equals(String.withCString("Or")) ||
                  op.equals(String.withCString("Xor")) || op.equals(String.withCString("Select")) ||
                  op.equals(String.withCString("="))))
                {
                String* w = String.withCString("a carried value updated by ");
                w.append(op);
                return w;
                }
            reductions = reductions + (u32)1;
            }
        if (iv == (IRInsn*)0)
            return String.withCString("no induction variable");
        // The bound must not change inside the loop.
        for (u32 k = (u32)0; k < cmp.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)cmp.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == iv.res())
                continue;
            if (!ppInvariant(o.val(), L, defOf, defBlk, (u32)0))
                {
                IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
                // Loaded each pass from addresses the loop does not move (a
                // std::vector's ends, `i < v.size()`): the block reads them
                // once, guarded against the loop's stores (ppOverlapGuard).
                if (self.ppLoadBound(o.val(), L, defOf, defBlk, (u32)0, new Array()))
                    continue;
                if (d == (IRInsn*)0 || !(d.isOp(opAdd) && ppStepOf(d, iv.res())))
                    return String.withCString("a bound computed in the loop");
                }
            }
        // One way out: the header's test. A `break` (or a return) leaves from
        // the body as well, and an iteration's work then depends on the ones
        // before it.
        for (u32 b = (u32)0; b < L.body().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)L.body().get(b);
            if (bb == H)
                continue;
            Array* ss = self.lrcSuccs(fn, bb);
            for (u32 k = (u32)0; k < ss.count(); k = k + (u32)1)
                if (!self.hasBlock(L.body(), (IRBlock*)ss.get(k)))
                    return String.withCString("a way out of the loop besides its test (break or return)");
            }
        // The body: stores only to array elements, no calls.
        for (u32 b = (u32)0; b < L.body().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)L.body().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.isCall())
                    {
                    String* w = ppCallWhy(n);
                    if (w != (String*)0)
                        return w;
                    }
                if (n.isOp(opStore))
                    {
                    IRValue* a = ((IROperand*)n.ops().get((u32)0)).val();
                    IRInsn* ad = a != (IRValue*)0 ? (IRInsn*)defOf.get((Hashable*)a) : (IRInsn*)0;
                    // A local slot used only inside the loop is each iteration's
                    // own scratch (an inlined callee's `u32 bits` behind a
                    // bitcast, say): private, as the scan treats a body's locals.
                    bool scratch = ad != (IRInsn*)0 && ad.isOp(opAddrOf) &&
                                   ppSlotOnlyIn(fn, L, ad);
                    // A field of an element (`pts[i].x = …`), or of a struct
                    // in one (`pts[i].tag.kind`), is an element's.
                    IRInsn* fa = ad;
                    for (u32 dd = 0; dd < 8 && fa != (IRInsn*)0 && fa.isOp(opFieldAddr)
                         && fa.ops().count() >= (u32)1 && ((IROperand*)fa.ops().get((u32)0)).kind() == (u8)OPK_USE; dd = dd + (u32)1)
                        {
                        fa = (IRInsn*)defOf.get((Hashable*)((IROperand*)fa.ops().get((u32)0)).val());
                        if (fa != (IRInsn*)0 && fa.isOp(opElementAddr))
                            ad = fa;
                        }
                    if (!scratch && (ad == (IRInsn*)0 || !ad.isOp(opElementAddr)))
                        return String.withCString("a store that is not to an array element");
                    }
                if (n.isOp(opReturn))
                    return String.withCString("a return");
                }
            }
        return (String*)0;
        }

    // The one stepping instruction of a conditional reduction's merge phi, or
    // 0: every incoming value is the accumulator itself or the same op on it.
    final IRInsn* ppCondStep(IRInsn* merge, IRValue* acc, Map* defOf)
        {
        IRInsn* one = (IRInsn*)0;
        for (u32 k = (u32)0; k + (u32)1 < merge.ops().count(); k = k + (u32)2)
            {
            IROperand* o = (IROperand*)merge.ops().get(k + (u32)1);
            if (o.kind() != (u8)OPK_USE)
                return (IRInsn*)0;
            if (o.val() == acc)
                continue;
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
            if (d == (IRInsn*)0 || !ppStepOf(d, acc))
                return (IRInsn*)0;
            if (one != (IRInsn*)0 && !one.op().equals(d.op()))
                return (IRInsn*)0;
            one = d;
            }
        return one;
        }

    // Why a call keeps the loop serial, or 0: a direct call to a function of
    // the program itself (not the standard library) is allowed, as the scan
    // allows it; the check later decides whether a device can run it.
    final String* ppCallWhy(IRInsn* n)
        {
        String* callee = (String*)0;
        for (u32 k = (u32)0; k < n.ops().count() && callee == (String*)0; k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() == (u8)OPK_SYM)
                callee = o.name();
            }
        if (callee == (String*)0)
            return String.withCString("an indirect call");
        // A class's one-time initialisation (Math.sqrt in a loop brings it):
        // thread-safe, and after the first time a load and a compare.
        if (callee.equals(String.withCString("_xtc_sinit_run")))
            return (String*)0;
        // A 16-bit float's conversions (FloatPack.xc): pure functions of their
        // arguments. A block calling them runs on the CPU (the check says why).
        if (callee.hasPrefix(String.withCString("_xt_fpk_")))
            return (String*)0;
        IRFunc* f = self.funcNamed(_ppModule, callee);
        if (f == (IRFunc*)0 || f.blocks().count() == (u32)0)
            {
            String* w = String.withCString("a call to ");
            w.append(callee);
            return w;
            }
        if (f.hasDbg() && f.dbgFile() < IRDbg.files().count())
            {
            String* fp = (String*)IRDbg.files().get(f.dbgFile());
            if (fp != (String*)0 && IRDbg.isLibraryPath(fp))
                {
                String* w = String.withCString("a call into the standard library (");
                w.append(callee);
                w.appendCString(")");
                return w;
                }
            }
        return (String*)0;
        }

    // The one operator every path from `acc` to v applies to it: "=" when v
    // is acc unchanged on every path, 0 when the paths disagree, the value is
    // used some other way, or the other operand depends on acc. Phis (merges,
    // inner loops' headers) are followed; one met again is part of the cycle.
    final String* ppChainOp(IRValue* v, IRValue* acc, Map* defOf, Set* seen, u32 depth)
        {
        if (v == acc)
            return String.withCString("=");
        if (depth > (u32)32)
            return (String*)0;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == (IRInsn*)0)
            return (String*)0;
        if (d.isOp(opPhi))
            {
            if (seen.contains((Hashable*)v))
                return String.withCString("=");
            seen.add((Hashable*)v);
            String* got = String.withCString("=");
            for (u32 k = (u32)0; k + (u32)1 < d.ops().count(); k = k + (u32)2)
                {
                IROperand* o = (IROperand*)d.ops().get(k + (u32)1);
                if (o.kind() != (u8)OPK_USE)
                    return (String*)0;
                String* one = ppChainOp(o.val(), acc, defOf, seen, depth + (u32)1);
                if (one == (String*)0)
                    return (String*)0;
                if (one.equals(String.withCString("=")))
                    continue;
                if (got.equals(String.withCString("=")))
                    got = one;
                else if (!got.equals(one))
                    return (String*)0;
                }
            return got;
            }
        // `Select c, a, b`: when c does not involve the accumulator, a merge
        // (if-conversion's form of `if (c) acc += x;`), followed like a phi;
        // when it does, a min or max (`acc = x < acc ? x : acc`): one arm the
        // accumulator unchanged, the other free of it.
        if (d.isOp(opSelect) && d.ops().count() == 3)
            {
            IROperand* c = (IROperand*)d.ops().get((u32)0);
            IROperand* x = (IROperand*)d.ops().get((u32)1);
            IROperand* y = (IROperand*)d.ops().get((u32)2);
            if (x.kind() != (u8)OPK_USE || y.kind() != (u8)OPK_USE)
                return (String*)0;
            bool cAcc = c.kind() == (u8)OPK_USE && ppDependsOn(c.val(), acc, defOf, (u32)0);
            if (!cAcc)
                {
                String* l = ppChainOp(x.val(), acc, defOf, seen, depth + (u32)1);
                String* r = ppChainOp(y.val(), acc, defOf, seen, depth + (u32)1);
                if (l == (String*)0 || r == (String*)0)
                    return (String*)0;
                if (l.equals(String.withCString("=")))
                    return r;
                if (r.equals(String.withCString("=")) || l.equals(r))
                    return l;
                return (String*)0;
                }
            bool xAcc = x.val() == acc;
            bool yAcc = y.val() == acc;
            if (xAcc == yAcc)
                return (String*)0;
            IRValue* other = xAcc ? y.val() : x.val();
            if (ppDependsOn(other, acc, defOf, (u32)0))
                return (String*)0;
            return String.withCString("Select");
            }
        // One operand on the accumulator's chain, the others free of it.
        String* inner = (String*)0;
        for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)d.ops().get(k);
            if (o.kind() != (u8)OPK_USE || ppIsMem(o.val()))
                continue;
            if (!ppDependsOn(o.val(), acc, defOf, (u32)0))
                continue;
            if (inner != (String*)0)
                return (String*)0;      // acc on two operands
            inner = ppChainOp(o.val(), acc, defOf, seen, depth + (u32)1);
            if (inner == (String*)0)
                return (String*)0;
            }
        if (inner == (String*)0)
            return (String*)0;
        if (inner.equals(String.withCString("=")) || inner.equals(d.op()))
            return d.op();
        return (String*)0;
        }

    // Whether v's value is computed from acc (through anything but a phi:
    // a phi is a path, followed by ppChainOp).
    // Exactly, however deep (MD5's 64 rounds are hundreds of operations): a
    // search of the values v is computed from, each once, stopping at phis.
    // The depth argument is kept for the callers; it no longer limits.
    final bool ppDependsOn(IRValue* v, IRValue* acc, Map* defOf, u32 depth)
        {
        Set* seen = new Set();
        Array* work = new Array();
        work.add((Object*)v);
        while (work.count() > (u32)0)
            {
            IRValue* x = (IRValue*)work.get(work.count() - (u32)1);
            work.removeAt(work.count() - (u32)1);
            if (x == acc)
                return true;
            if (seen.contains((Hashable*)x))
                continue;
            seen.add((Hashable*)x);
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)x);
            if (d == (IRInsn*)0)
                continue;
            if (d.isOp(opPhi))
                {
                for (u32 k = (u32)0; k + (u32)1 < d.ops().count(); k = k + (u32)2)
                    {
                    IROperand* o = (IROperand*)d.ops().get(k + (u32)1);
                    if (o.kind() == (u8)OPK_USE && o.val() == acc)
                        return true;
                    }
                continue;
                }
            for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)d.ops().get(k);
                if (o.kind() == (u8)OPK_USE && o.val() != (IRValue*)0 && !ppIsMem(o.val()))
                    work.add((Object*)o.val());
                }
            }
        return false;
        }

    // A memory token: it orders the loads and stores, it carries no value.
    final bool ppIsMem(IRValue* v)
        {
        return v != (IRValue*)0 && v.ty() != (String*)0 && IRType.is(v.ty(), tyMem);
        }

    // Whether the frame slot `addr` takes the address of is reached only from
    // inside the loop (no AddrOf of it anywhere else in the function).
    final bool ppSlotOnlyIn(IRFunc* fn, LRCLoop* L, IRInsn* addr)
        {
        if (addr.ops().count() == (u32)0)
            return false;
        IROperand* slot = (IROperand*)addr.ops().get((u32)0);
        if (slot.kind() != (u8)OPK_USE)
            return false;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            if (hasBlock(L.body(), bb))
                continue;
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isOp(opAddrOf) || n.ops().count() == 0)
                    continue;
                IROperand* o = (IROperand*)n.ops().get((u32)0);
                if (o.kind() == (u8)OPK_USE && o.val() == slot.val())
                    return false;
                }
            }
        return true;
        }

    final bool ppIsPositiveConst(IROperand* o, Map* defOf)
        {
        if (o.kind() == (u8)OPK_IMMI)
            return o.imm() > (i64)0;
        if (o.kind() != (u8)OPK_USE)
            return false;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)o.val());
        // Through the widenings the lowering wraps a small literal in.
        while (d != (IRInsn*)0 && (d.isOp(opZExt) || d.isOp(opSExt)) &&
               d.ops().count() > (u32)0 && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
            d = (IRInsn*)defOf.get((Hashable*)((IROperand*)d.ops().get((u32)0)).val());
        if (d == (IRInsn*)0 || !d.isOp(opConst) || d.ops().count() == 0)
            return false;
        IROperand* c = (IROperand*)d.ops().get((u32)0);
        return c.kind() == (u8)OPK_IMMI && c.imm() > (i64)0;
        }

    // Whether v is the same on every iteration: defined outside the loop, or a
    // constant, or pure arithmetic on such values (the lowering puts
    // `(u32)D + (u32)1` and `1 << 18` in the header).
    // Whether the loop calls anything that may touch memory (and so move
    // what a bound or a base reads); the runtime's class initialisation and
    // functions that touch no memory do not.
    final bool ppHasCall(LRCLoop* L)
        {
        for (u32 b = (u32)0; b < L.body().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)L.body().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (!n.isCall())
                    continue;
                if (n.isOp(opCall) && n.ops().count() > 0
                    && ((IROperand*)n.ops().get((u32)0)).kind() == (u8)OPK_SYM)
                    {
                    String* callee = ((IROperand*)n.ops().get((u32)0)).name();
                    if (callee.equals(String.withCString("_xtc_sinit_run")) || ppPureFn(callee, (u32)0))
                        continue;
                    }
                return true;
                }
            }
        return false;
        }

    // The values in the loop that address v is made of (pure arithmetic over
    // values from outside it), into `into`.
    final void ppAddrChain(IRValue* v, LRCLoop* L, Map* defOf, Map* defBlk, Array* into, u32 depth)
        {
        if (!ppDefinedIn(defBlk, v, L) || depth > (u32)8 || into.indexOf((Object*)v) != (u32)$FFFFFFFF)
            return;
        into.add((Object*)v);
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == (IRInsn*)0)
            return;
        for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)d.ops().get(k);
            if (o.kind() == (u8)OPK_USE)
                self.ppAddrChain(o.val(), L, defOf, defBlk, into, depth + (u32)1);
            }
        }

    // Whether a load of type t reads at most 8 bytes: an integer, a float or
    // a pointer (the span the guard keeps clear of the loop's stores).
    final bool ppScalarLoad(String* t)
        {
        return IRType.bytes(t) > 0 || (t != (String*)0 && IRType.isPtr(t));
        }

    // Whether v is a load the memory check took as one from an address the
    // loop does not move (in _ppInvLoads).
    final bool ppInvLoaded(IRValue* v, LRCLoop* L, Map* defOf, Map* defBlk)
        {
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == (IRInsn*)0 || !d.isOp(opLoad))
            return false;
        for (u32 q = (u32)0; q < _ppInvLoads.count(); q = q + (u32)1)
            if ((IRInsn*)_ppInvLoads.get(q) == d)
                return true;
        return false;
        }

    // Whether two addresses are one: the same value, or the same field or
    // constant element of one, through casts.
    final bool ppSameAddr(IRValue* a, IRValue* b, Map* defOf, u32 depth)
        {
        for (u32 w = (u32)0; w < (u32)2; w = w + (u32)1)
            {
            IRValue* x = w == (u32)0 ? a : b;
            IRInsn* d = (IRInsn*)defOf.get((Hashable*)x);
            while (d != (IRInsn*)0 && d.isOp(opBitcast) && d.ops().count() == 1
                   && ((IROperand*)d.ops().get((u32)0)).kind() == (u8)OPK_USE)
                {
                x = ((IROperand*)d.ops().get((u32)0)).val();
                d = (IRInsn*)defOf.get((Hashable*)x);
                }
            if (w == (u32)0)
                a = x;
            else
                b = x;
            }
        if (a == b)
            return true;
        if (depth > (u32)4)
            return false;
        IRInsn* da = (IRInsn*)defOf.get((Hashable*)a);
        IRInsn* db = (IRInsn*)defOf.get((Hashable*)b);
        if (da == (IRInsn*)0 || db == (IRInsn*)0 || !da.op().equals(db.op()) || da.ops().count() != db.ops().count()
            || da.res() == (IRValue*)0 || db.res() == (IRValue*)0 || !da.res().ty().equals(db.res().ty())
            || !(da.isOp(opFieldAddr) || da.isOp(opElementAddr)))
            return false;
        for (u32 k = (u32)0; k < da.ops().count(); k = k + (u32)1)
            {
            IROperand* oa = (IROperand*)da.ops().get(k);
            IROperand* ob = (IROperand*)db.ops().get(k);
            if (oa.kind() != ob.kind())
                return false;
            if (oa.kind() == (u8)OPK_USE)
                {
                i64 ca = (i64)0;
                i64 cb = (i64)0;
                if (k > (u32)0 && self.constValue(defOf, oa, &ca) && self.constValue(defOf, ob, &cb))
                    {
                    if (ca != cb)
                        return false;
                    }
                else if (!self.ppSameAddr(oa.val(), ob.val(), defOf, depth + (u32)1))
                    return false;
                }
            else if (oa.kind() == (u8)OPK_IMMI)
                {
                if (oa.imm() != ob.imm())
                    return false;
                }
            else
                return false;
            }
        return true;
        }

    // Whether v is pure arithmetic over values from outside the loop and
    // loads from addresses that are (a std::vector's ends, reloaded each pass
    // because a store might reach them); the loads go into `loads`.
    final bool ppLoadBound(IRValue* v, LRCLoop* L, Map* defOf, Map* defBlk, u32 depth, Array* loads)
        {
        if (!ppDefinedIn(defBlk, v, L))
            return true;
        if (depth > (u32)8)
            return false;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == (IRInsn*)0)
            return false;
        u16 oc = d.opc();
        if (oc == opConst)
            return true;
        if (oc == opLoad)
            {
            if (self.ppHasCall(L) || d.ops().count() < (u32)1 || ((IROperand*)d.ops().get((u32)0)).kind() != (u8)OPK_USE
                || !ppInvariant(((IROperand*)d.ops().get((u32)0)).val(), L, defOf, defBlk, (u32)0))
                return false;
            if (!self.ppScalarLoad(d.res().ty()))
                return false;
            loads.add((Object*)d);
            return true;
            }
        if (d.memRes() != (IRValue*)0 || d.isCall() || oc == opPhi)
            return false;
        for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)d.ops().get(k);
            if (o.kind() == (u8)OPK_USE && !ppLoadBound(o.val(), L, defOf, defBlk, depth + (u32)1, loads))
                return false;
            }
        return true;
        }

    // v made again in b: what the loop computes, the loads among it reading
    // memory as _ppRematMem (threaded); a value from outside the loop is used
    // as it is.
    final IRValue* ppRematMem(IRBlock* b, IRValue* v, Map* defOf, Map* defBlk, LRCLoop* L)
        {
        if (!ppDefinedIn(defBlk, v, L))
            return v;
        IRValue* h = _ppHoisted == (Map*)0 ? (IRValue*)0 : (IRValue*)_ppHoisted.get((Hashable*)v);
        if (h != (IRValue*)0)
            return h;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        IRInsn* c = IRInsn.withOpOf(d);
        IRValue* r = new IRValue(v.ty());
        c.setRes(r);
        if (d.isOp(opLoad))
            {
            c.add(IROperand.useVal(self.ppRematMem(b, ((IROperand*)d.ops().get((u32)0)).val(), defOf, defBlk, L)));
            c.add(IROperand.useVal(_ppRematMem));
            IRValue* mo = new IRValue(String.withCString("Mem"));
            c.setMemRes(mo);
            b.add(c);
            _ppRematMem = mo;
            return r;
            }
        if (d.isOp(opConst))
            c.add((IROperand*)d.ops().get((u32)0));
        else
            for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)d.ops().get(k);
                c.add(o.kind() == (u8)OPK_USE ? IROperand.useVal(self.ppRematMem(b, o.val(), defOf, defBlk, L)) : o);
                }
        if (d.pred() != (String*)0)
            c.setPred(d.pred());
        b.add(c);
        return r;
        }

    final bool ppInvariant(IRValue* v, LRCLoop* L, Map* defOf, Map* defBlk, u32 depth)
        {
        if (!ppDefinedIn(defBlk, v, L))
            return true;
        if (depth > (u32)8)
            return false;
        IRInsn* d = (IRInsn*)defOf.get((Hashable*)v);
        if (d == (IRInsn*)0)
            return false;
        u16 oc = d.opc();
        if (oc == opConst)
            return true;
        // Pure: touches no memory (no memory result) and is no phi, load or
        // call — arithmetic, shifts, widenings and the like.
        if (d.memRes() != (IRValue*)0 || d.isCall() || oc == opPhi ||
            oc == opLoad)
            return false;
        for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)d.ops().get(k);
            if (o.kind() == (u8)OPK_USE && !ppInvariant(o.val(), L, defOf, defBlk, depth + (u32)1))
                return false;
            }
        return true;
        }

    // The exit test reads the induction variable (or its next value).
    final bool ppCmpUses(IRInsn* cmp, IRValue* phi, IRValue* next)
        {
        for (u32 k = (u32)0; k < cmp.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)cmp.ops().get(k);
            if (o.kind() == (u8)OPK_USE && (o.val() == phi || o.val() == next))
                return true;
            }
        return false;
        }

    final bool ppStepOf(IRInsn* d, IRValue* phi)
        {
        for (u32 k = (u32)0; k < d.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)d.ops().get(k);
            if (o.kind() == (u8)OPK_USE && o.val() == phi)
                return true;
            }
        return false;
        }
    }
