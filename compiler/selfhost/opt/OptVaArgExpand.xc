// OptVaArgExpand.xc — the VaArgExpand pass, ported from src/xtc/ir/XTIROptVaArgExpand.m.
// One of the files class Opt is split into (2026-11-01), so the split build
// compiles the optimiser side by side; Opt.xc says how the files layer.

#import "Foundation.xc"
#import <Ir>
#import "IrDefs.xc"
#import <IrParse>
#import "Process.xc"
#import "OptDefs.xc"
#import <OptBase>

    class Opt (VaArgExpand)
    {

    // ── vaarg-expand ─────────────────────────────────────────────────────
    //
    // MANDATORY on every target whose varargs travel in the pack buffer: the
    // back end has no case for the abstract VaStart/VaArg, so they are gone by
    // the time it runs whatever the level. (arm9 passes its tail in registers
    // and lowers the ops itself, which is why the profile turns this off.)
    //
    // `VaStart` points the cursor at the caller's pack area (the pack pointer,
    // the function's last parameter before Mem); `VaArg` reads the argument
    // there at the result type and advances the cursor past it (#1315). It runs
    // on every target, for the xc variadics; a C-convention one is left to the
    // back ends that have a native va_list (arm64, arm9).
    final void vaArgExpand(IRModule* m)
        {
        for (u32 f = (u32)0; f < m.funcs().count(); f = f + (u32)1)
            vaInFunc(m, (IRFunc*)m.funcs().get(f));
        }

    // An xc variadic reads its tail through the pack pointer its caller passed,
    // its last parameter before Mem (#1315). A C-convention variadic (an
    // exported definition) is left to a target that has a native va_list.
    final bool packedFn(IRModule* m, IRFunc* fn)
        {
        IRSymbol* s = symNamed(m, fn.name());
        if (s == (IRSymbol*)0 || !s.variadic() || s.cabi() || s.attr(String.withCString("exported")))
            return false;
        return fn.params().count() >= (u32)2;
        }

    final void vaInFunc(IRModule* m, IRFunc* fn)
        {
        if (!hasVaOps(fn) || !packedFn(m, fn))
            return;
        IRValue* pack = (IRValue*)fn.params().get(fn.params().count() - (u32)2);
        // old value -> its replacement; the originals leave the IR, so every
        // remaining use of one is rewritten in a second walk.
        Map* remap = new Map();
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            Array* out = new Array();
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.isOp(opVaStart))
                    expandVaStart(n, out, remap, pack);
                else if (n.isOp(opVaArg))
                    expandVaArg(m, n, out, remap);
                else
                    out.add((Object*)n);
                }
            bb.setInsns(out);
            }
        applyRemap(fn, remap);
        }

    final bool hasVaOps(IRFunc* fn)
        {
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                u16 oc = ((IRInsn*)bb.insns().get(i)).opc();
                if (oc == opVaStart || oc == opVaArg)
                    return true;
                }
            }
        return false;
        }

    final void push(Array* out, IRInsn* n)
        {
        out.add((Object*)n);
        }

    // Read one argument out of the buffer at `slotPtr`. Three shapes: a struct
    // stays IN the buffer and only its address is handed back; a narrow int was
    // widened by the packer and is read wide and truncated; everything else is
    // one load at its own type.
    final IRValue* readVaSlot(IRModule* m, Array* out, String* resT,
                        IRValue* slotPtr, IRValue* m1)
        {
        if (isStructPtr(resT))
            {
            IRValue* r = new IRValue(resT);
            IRInsn* bc = IRInsn.with(String.withCString("Bitcast"));
            bc.setRes(r);
            bc.add(IROperand.useVal(slotPtr));
            push(out, bc);
            u32 w = aggWidth(m, resT);
            if (w > (u32)0)
                _vaAdvance = w;
            return r;
            }
        u32 intW = _profile != (OptProfile*)0 ? _profile.intBytes() : (u32)4;
        if (isNarrowInt(resT) && irWidthOf(resT) < intW)
            {
            // The packer promoted a narrow int to `int` (2 bytes on the 6502, 4
            // elsewhere): read it at that width and truncate. Reading the
            // narrow width at the slot's start takes the HIGH half on a
            // big-endian target, and the next argument's bytes on any target.
            bool sgn = IRType.is(resT, tyI8) || IRType.is(resT, tyI16);
            String* wide = intW == (u32)2 ? String.withCString(sgn ? "I16" : "U16")
                                                         : String.withCString(sgn ? "I32" : "U32");
            IRValue* wv = new IRValue(wide);
            IRValue* m2 = new IRValue(String.withCString("Mem"));
            IRInsn* l2 = IRInsn.with(String.withCString("Load"));
            l2.setRes(wv);
            l2.setMemRes(m2);
            l2.add(IROperand.useVal(slotPtr));
            l2.add(IROperand.useVal(m1));
            push(out, l2);
            _vaMem = m2;
            IRValue* r = new IRValue(resT);
            IRInsn* tr = IRInsn.with(String.withCString("Trunc"));
            tr.setRes(r);
            tr.add(IROperand.useVal(wv));
            push(out, tr);
            return r;
            }
        if (IRType.is(resT, tyF32))
            {
            // The packer promoted a float to double, as C does: read the
            // double and narrow it.
            IRValue* dv = new IRValue(String.withCString("F64"));
            IRValue* m3 = new IRValue(String.withCString("Mem"));
            IRInsn* l3 = IRInsn.with(String.withCString("Load"));
            l3.setRes(dv);
            l3.setMemRes(m3);
            l3.add(IROperand.useVal(slotPtr));
            l3.add(IROperand.useVal(m1));
            push(out, l3);
            _vaMem = m3;
            IRValue* fr = new IRValue(resT);
            IRInsn* nt = IRInsn.with(String.withCString("FpTrunc"));
            nt.setRes(fr);
            nt.add(IROperand.useVal(dv));
            push(out, nt);
            return fr;
            }
        IRValue* m2 = new IRValue(String.withCString("Mem"));
        IRValue* r = new IRValue(resT);
        IRInsn* l2 = IRInsn.with(String.withCString("Load"));
        l2.setRes(r);
        l2.setMemRes(m2);
        l2.add(IROperand.useVal(slotPtr));
        l2.add(IROperand.useVal(m1));
        push(out, l2);
        _vaMem = m2;
        return r;
        }

    // VaStart cursorAddr, memIn → Store(cursorAddr, pack, memIn): the cursor
    // holds a pointer to the next argument in the caller's pack area.
    final void expandVaStart(IRInsn* va, Array* out, Map* remap, IRValue* pack)
        {
        IROperand* cursorAddr = (IROperand*)va.ops().get((u32)0);
        IROperand* memIn = (IROperand*)va.ops().get((u32)1);
        IRValue* newMem = new IRValue(String.withCString("Mem"));
        IRInsn* st = IRInsn.with(String.withCString("Store"));
        st.setMemRes(newMem);
        st.add(cursorAddr);
        st.add(IROperand.useVal(pack));
        st.add(memIn);
        push(out, st);
        if (va.memRes() != 0)
            remap.set((Hashable*)va.memRes(), (Object*)newMem);
        }

    // VaArg cursorAddr, memIn → p = Load(cursorAddr); the argument read at p;
    // Store(cursorAddr, p + the slot's stride).
    final void expandVaArg(IRModule* m, IRInsn* va, Array* out, Map* remap)
        {
        IROperand* cursorAddr = (IROperand*)va.ops().get((u32)0);
        IROperand* memIn = (IROperand*)va.ops().get((u32)1);
        String* resT = va.res().ty();
        String* u8Ptr = String.withCString("Ptr(U8, unbanked)");

        IRValue* slotPtr = new IRValue(u8Ptr);
        IRValue* m1 = new IRValue(String.withCString("Mem"));
        IRInsn* ld = IRInsn.with(String.withCString("Load"));
        ld.setRes(slotPtr);
        ld.setMemRes(m1);
        ld.add(cursorAddr);
        ld.add(memIn);
        push(out, ld);

        // The packer's fixed slot stride, unless the value IS the struct in the
        // pack area — then the pointer is handed back and the cursor steps over
        // the struct itself. `_vaAdvance` / `_vaMem` are how the shape below
        // reports back: the three cases differ in result, memory and stride.
        _vaAdvance = (u32)8;
        _vaMem = m1;
        IRValue* newResult = readVaSlot(m, out, resT, slotPtr, m1);
        IRValue* delta = new IRValue(String.withCString("U16"));
        IRInsn* dk = IRInsn.with(String.withCString("Const"));
        dk.setRes(delta);
        dk.add(IROperand.immU(_vaAdvance, String.withCString("U16")));
        push(out, dk);
        IRValue* next = new IRValue(u8Ptr);
        IRInsn* ea = IRInsn.with(String.withCString("ElementAddr"));
        ea.setRes(next);
        ea.add(IROperand.useVal(slotPtr));
        ea.add(IROperand.useVal(delta));
        push(out, ea);

        IRValue* newMem = new IRValue(String.withCString("Mem"));
        IRInsn* st = IRInsn.with(String.withCString("Store"));
        st.setMemRes(newMem);
        st.add(cursorAddr);
        st.add(IROperand.useVal(next));
        st.add(IROperand.useVal(_vaMem));
        push(out, st);

        if (va.res() != 0)
            remap.set((Hashable*)va.res(), (Object*)newResult);
        if (va.memRes() != 0)
            remap.set((Hashable*)va.memRes(), (Object*)newMem);
        }

    final bool isStructPtr(String* t)
        {
        return t.hasPrefix(String.withCString("Ptr(Agg("));
        }

    final bool isNarrowInt(String* t)
        {
        return IRType.is(t, tyU8) || IRType.is(t, tyI8) || IRType.is(t, tyBool)
               || IRType.is(t, tyU16) || IRType.is(t, tyI16);
        }

    final u32 irWidthOf(String* t)
        {
        return IRType.bytes(t);
        }

    // `Ptr(Agg(N), unbanked)` -> the size layout N records.
    final u32 aggWidth(IRModule* m, String* t)
        {
        u32 i = (u32)8; // past `Ptr(Agg(`
        u32 id = (u32)0;
        while (i < t.byteLength())
            {
            u8 c = t.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                break;
            id = id * (u32)10 + (u32)(c - (u8)'0');
            i = i + (u32)1;
            }
        if (id >= m.layouts().count())
            return (u32)0;
        return ((IRLayout*)m.layouts().get(id)).size();
        }

    final void applyRemap(IRFunc* fn, Map* remap)
        {
        if (remap.count() == (u32)0)
            return;
        for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)fn.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                remapUses((IRInsn*)bb.phis().get(i), remap);
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                remapUses((IRInsn*)bb.insns().get(i), remap);
            if (bb.term() != 0)
                remapUses(bb.term(), remap);
            }
        }

    final void remapUses(IRInsn* n, Map* remap)
        {
        for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
            {
            IROperand* o = (IROperand*)n.ops().get(k);
            if (o.kind() != (u8)OPK_USE || o.val() == 0)
                continue;
            Object* to = remap.get((Hashable*)o.val());
            if (to == 0)
                continue;
            n.ops().set(k, (Object*)IROperand.useVal((IRValue*)to));
            }
        }
    }
