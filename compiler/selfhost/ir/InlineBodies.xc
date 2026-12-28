// InlineBodies.xc — the IR of a library's small, self-contained functions,
// carried in its interface so a program that takes the library still inlines
// them (#566): libRuntimeSupport's trivial accessors (Array.count,
// String.byteAt…) for a program built with --foundation-lib.
// =================================================================
//
// A body is self-contained when it is a LEAF — no call of any kind, direct
// or indirect, no dispatch, no invoke, no inline asm — and every operand of
// every instruction, phi and terminator is one of its own values, an
// immediate or one of its own blocks: no symbol's address, no constant-pool
// entry. It then depends on nothing in the program but the layouts its types
// name, and those travel with it. A layout is a type's index into its
// module's table (`Agg(4)`), so the bodies' layouts are numbered from 0 here
// and moved past the program's own when they are added to it.
//
// Injected bodies are marked `inline: only`: the inliner may take them, and
// a definition so marked is never emitted — a call that is not inlined goes
// to the library's copy of the function.
#import "Foundation.xc"
#import <Ir>
#import "IrDefs.xc"

class InlineBodies
{
    u8 _unused;
    void init(void) { _unused = (u8)0; }

    // The most instructions a carried body may have: the accessors the
    // profile named are a load or two and a return.
    static u32 maxInsns(void) { return (u32)16; }

    static bool operandsOwn(IRInsn* ins)
        {
        if (ins == (IRInsn*)0)
            return true;
        for (u32 k = (u32)0; k < ins.ops().count(); k = k + (u32)1)
            {
            u8 kind = ((IROperand*)ins.ops().get(k)).kind();
            if (kind != (u8)OPK_USE && kind != (u8)OPK_IMMI && kind != (u8)OPK_IMMF && kind != (u8)OPK_BLOCK)
                return false;
            }
        return true;
        }

    // An instruction a carried body may hold: a leaf's own work, with every
    // operand its own value, an immediate or one of its blocks. A call that
    // goes through a register is still a call — `CallIndirect`'s callee is a
    // USE like any other — so the opcode is tested, not only its operands.
    static bool ownInsn(IRInsn* ins)
        {
        if (ins == (IRInsn*)0)
            return true;
        u16 oc = ins.opc();
        if (ins.opHas((u32)OPF_CALL) || ins.opHas((u32)OPF_DISPATCH))
            return false;
        if (oc == (u16)opInvoke || oc == (u16)opAsm)
            return false;
        return InlineBodies.operandsOwn(ins);
        }

    // Whether `f` can be carried: a small leaf.
    static bool selfContained(IRFunc* f)
        {
        u32 n = (u32)0;
        for (u32 b = (u32)0; b < f.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)f.blocks().get(b);
            for (u32 i = (u32)0; i < bb.phis().count(); i = i + (u32)1)
                if (!InlineBodies.ownInsn((IRInsn*)bb.phis().get(i)))
                    return false;
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1)
                {
                if (!InlineBodies.ownInsn((IRInsn*)bb.insns().get(i)))
                    return false;
                n = n + (u32)1;
                }
            if (!InlineBodies.ownInsn(bb.term()))
                return false;
            }
        return f.blocks().count() > (u32)0 && n <= InlineBodies.maxInsns();
        }

    // `text`, a carried function's IR, marked `inline: only`: available to the
    // inliner and never emitted (#566). The line goes last among the header's
    // lines — after the header itself and any `simd:` or `frame:` line —
    // which is where the parser's order of them expects `inline:`.
    static String* inlineOnly(String* text)
        {
        u32 at = text.byteIndexOf(String.withCString("\n"));
        if (at == String.notFound())
            return text;
        at = at + (u32)1;
        // A block's label is the first line that ends with `:`; a header line
        // (`frame: { ... }`, `abi: sret`) never does.
        while (at < text.byteLength())
            {
            u32 nl = text.byteIndexOf(String.withCString("\n"), at);
            if (nl == String.notFound())
                nl = text.byteLength();
            if (nl > at && text.byteAt(nl - (u32)1) == (u8)':')
                break;
            at = nl + (u32)1;
            }
        if (at >= text.byteLength())
            return text;
        String* out = text.substringBytes((u32)0, at);
        out.appendCString("    inline: only\n");
        out.append(text.substringFromByte(at));
        return out;
        }

    // Every `Agg(<n>)` in `text`, as the numbers, in order.
    static Array* aggRefs(String* text)
        {
        Array* out = new Array();
        u32 len = text.byteLength();
        u32 i = (u32)0;
        while (i + (u32)4 < len)
            {
            if (text.byteAt(i) == (u8)'A' && text.byteAt(i + (u32)1) == (u8)'g' && text.byteAt(i + (u32)2) == (u8)'g'
                && text.byteAt(i + (u32)3) == (u8)'(')
                {
                u32 j = i + (u32)4;
                u32 v = (u32)0;
                bool digits = false;
                while (j < len && text.byteAt(j) >= (u8)'0' && text.byteAt(j) <= (u8)'9')
                    {
                    v = v * (u32)10 + (u32)(text.byteAt(j) - (u8)'0');
                    digits = true;
                    j = j + (u32)1;
                    }
                if (digits && j < len && text.byteAt(j) == (u8)')')
                    out.add((Object*)Number.withU32(v));
                i = j;
                continue;
                }
            i = i + (u32)1;
            }
        return out;
        }

    // `text` with each `Agg(<n>)` renumbered through `map` (old -> new, as
    // Numbers keyed by the old number's String), or by `shift` when map is 0.
    static String* renumber(String* text, Map* map, u32 shift)
        {
        String* out = new String();
        u32 len = text.byteLength();
        u32 i = (u32)0;
        while (i < len)
            {
            if (i + (u32)4 < len && text.byteAt(i) == (u8)'A' && text.byteAt(i + (u32)1) == (u8)'g'
                && text.byteAt(i + (u32)2) == (u8)'g' && text.byteAt(i + (u32)3) == (u8)'(')
                {
                u32 j = i + (u32)4;
                u32 v = (u32)0;
                bool digits = false;
                while (j < len && text.byteAt(j) >= (u8)'0' && text.byteAt(j) <= (u8)'9')
                    {
                    v = v * (u32)10 + (u32)(text.byteAt(j) - (u8)'0');
                    digits = true;
                    j = j + (u32)1;
                    }
                if (digits && j < len && text.byteAt(j) == (u8)')')
                    {
                    u32 nv = v + shift;
                    if (map != (Map*)0)
                        nv = ((Number*)map.get((Hashable*)String.withU32(v))).asU32();
                    out.appendCString("Agg(");
                    out.append(String.withU32(nv));
                    out.appendCString(")");
                    i = j + (u32)1;
                    continue;
                    }
                }
            out.appendByte(text.byteAt(i));
            i = i + (u32)1;
            }
        return out;
        }

    // Where `Agg(` starts in `text` at or after `from`, or notFound.
    static u32 aggAt(String* text, u32 from)
        {
        u32 len = text.byteLength();
        u32 i = from;
        while (i + (u32)4 < len)
            {
            if (text.byteAt(i) == (u8)'A' && text.byteAt(i + (u32)1) == (u8)'g'
                && text.byteAt(i + (u32)2) == (u8)'g' && text.byteAt(i + (u32)3) == (u8)'(')
                return i;
            i = i + (u32)1;
            }
        return String.notFound();
        }

    // The index of the `)` closing `Agg(` at `at`, or notFound; `aggNum` reads
    // the number between.
    static u32 aggEnd(String* text, u32 at)
        {
        u32 j = at + (u32)4;
        while (j < text.byteLength() && text.byteAt(j) >= (u8)'0' && text.byteAt(j) <= (u8)'9')
            j = j + (u32)1;
        if (j < text.byteLength() && text.byteAt(j) == (u8)')')
            return j;
        return String.notFound();
        }

    static u32 aggNum(String* text, u32 at)
        {
        u32 j = at + (u32)4;
        u32 v = (u32)0;
        while (j < text.byteLength() && text.byteAt(j) >= (u8)'0' && text.byteAt(j) <= (u8)'9')
            {
            v = v * (u32)10 + (u32)(text.byteAt(j) - (u8)'0');
            j = j + (u32)1;
            }
        return v;
        }

    // Whether two layout bodies are the same type: the same text, with each
    // pair of `Agg(<n>)` naming layouts that are themselves the same. `la`
    // and `lb` are the layout tables the two bodies' numbers index; `seen`
    // holds the pairs being compared (a layout that names a pointer to
    // itself).
    static bool sameLayout(String* ta, Array* la, String* tb, Array* lb, Map* seen)
        {
        u32 ia = (u32)0;
        u32 ib = (u32)0;
        while (ia < ta.byteLength() && ib < tb.byteLength())
            {
            u32 na = InlineBodies.aggAt(ta, ia);
            u32 nb = InlineBodies.aggAt(tb, ib);
            if (na == String.notFound() || nb == String.notFound())
                return na == String.notFound() && nb == String.notFound()
                       && ta.substringFromByte(ia).equals(tb.substringFromByte(ib));
            if (!ta.substringBytes(ia, na - ia).equals(tb.substringBytes(ib, nb - ib)))
                return false;
            u32 ea = InlineBodies.aggEnd(ta, na);
            u32 eb = InlineBodies.aggEnd(tb, nb);
            if (ea == String.notFound() || eb == String.notFound())
                return false;
            u32 va = InlineBodies.aggNum(ta, na);
            u32 vb = InlineBodies.aggNum(tb, nb);
            if (va >= la.count() || vb >= lb.count())
                return false;
            String* key = String.withFormat("%lu|%lu", va, vb);
            if (seen.get((Hashable*)key) == (Object*)0)
                {
                seen.set((Hashable*)key, (Object*)key);
                if (!InlineBodies.sameLayout((String*)la.get(va), la, (String*)lb.get(vb), lb, seen))
                    return false;
                }
            ia = ea + (u32)1;
            ib = eb + (u32)1;
            }
        return ia == ta.byteLength() && ib == tb.byteLength();
        }

    // A layout's text after its `layout <n>: ` prefix, without the newline.
    static String* layoutBody(IRLayout* l, u32 n)
        {
        String* t = l.text(n);
        u32 c = t.byteIndexOf(String.withCString(": "));
        String* b = c == String.notFound() ? t : t.substringFromByte(c + (u32)2);
        while (b.byteLength() > (u32)0 && b.byteAt(b.byteLength() - (u32)1) == (u8)10)
            b = b.substringBytes((u32)0, b.byteLength() - (u32)1);
        return b;
        }

    static void jsonString(String* out, String* v)
        {
        out.appendByte((u8)34);
        for (u32 i = (u32)0; i < v.byteLength(); i = i + (u32)1)
            {
            u8 c = v.byteAt(i);
            if (c == (u8)34 || c == (u8)92) { out.appendByte((u8)92); out.appendByte(c); }
            else if (c == (u8)10) out.appendCString("\\n");
            else if (c == (u8)9) out.appendCString("\\t");
            else out.appendByte(c);
            }
        out.appendByte((u8)34);
        }

    // `irText` (a module's text, as IRModule.textP prints it) with the carried
    // bodies added: their layouts after its own, renumbered past them, and
    // each function the module declares and does not define, as an
    // `inline: only` definition. `layouts` and `names`/`funcs` are the
    // interface's `bodies` value, read. Returns the text unchanged when
    // nothing applies.
    static String* inject(String* irText, Array* layouts, Array* names, Array* funcs)
        {
        if (names.count() == (u32)0)
            return irText;
        // The module's own layouts: lines `  layout <n>: …`, first in the text.
        u32 nLayouts = (u32)0;
        u32 afterLayouts = irText.byteIndexOf(String.withCString("\n"));
        if (afterLayouts == String.notFound())
            return irText;
        afterLayouts = afterLayouts + (u32)1;
        String* lp = String.withCString("  layout ");
        Array* own = new Array();   // the module's own layout bodies, by number
        while (afterLayouts < irText.byteLength()
               && irText.substringBytes(afterLayouts, lp.byteLength() <= irText.byteLength() - afterLayouts
                                                     ? lp.byteLength() : irText.byteLength() - afterLayouts).equals(lp))
            {
            u32 nl = irText.byteIndexOf(String.withCString("\n"), afterLayouts);
            if (nl == String.notFound())
                return irText;
            String* line = irText.substringBytes(afterLayouts, nl - afterLayouts);
            u32 c = line.byteIndexOf(String.withCString(": "));
            own.add((Object*)(c == String.notFound() ? line : line.substringFromByte(c + (u32)2)));
            afterLayouts = nl + (u32)1;
            nLayouts = nLayouts + (u32)1;
            }
        // Each carried layout takes the number the module already gives a
        // layout of the same type, when it has one: the program's own `Array`
        // layout and the library's are one type, and two numbers for it would
        // leave a carried body's self (Ptr(Agg(<the library's>))) standing for
        // another layout than the receiver it is inlined into. Only a layout
        // the module lacks is added, past its own.
        Map* map = new Map();       // carried number -> the module's number
        Array* added = new Array(); // carried bodies the module has not got
        for (u32 i = (u32)0; i < layouts.count(); i = i + (u32)1)
            {
            String* body = (String*)layouts.get(i);
            u32 to = (u32)$FFFF_FFFF;
            for (u32 e = (u32)0; e < own.count() && to == (u32)$FFFF_FFFF; e = e + (u32)1)
                if (InlineBodies.sameLayout(body, layouts, (String*)own.get(e), own, new Map()))
                    to = e;
            for (u32 p = (u32)0; p < i && to == (u32)$FFFF_FFFF; p = p + (u32)1)
                if (InlineBodies.sameLayout(body, layouts, (String*)layouts.get(p), layouts, new Map()))
                    to = ((Number*)map.get((Hashable*)String.withU32(p))).asU32();
            if (to == (u32)$FFFF_FFFF)
                {
                to = nLayouts + added.count();
                added.add((Object*)body);
                }
            map.set((Hashable*)String.withU32(i), (Object*)Number.withU32(to));
            }
        String* out = irText.substringBytes((u32)0, afterLayouts);
        for (u32 i = (u32)0; i < added.count(); i = i + (u32)1)
            {
            out.appendCString("  layout ");
            out.append(String.withU32(nLayouts + i));
            out.appendCString(": ");
            out.append(InlineBodies.renumber((String*)added.get(i), map, (u32)0));
            out.appendCString("\n");
            }
        String* rest = irText.substringFromByte(afterLayouts);
        // Each carried function the module declares and does not define: its
        // body added, marked `inline: only`, before the module's end. The
        // symbol's attributes are left as the module declared them: a body is
        // never given the `static` of a class method.
        String* tail = new String();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* nm = (String*)names.get(i);
            String* def = String.withCString("  function ");
            def.append(nm);
            def.appendCString("(");
            if (rest.byteIndexOf(def) != String.notFound())
                continue;
            String* sym = String.withCString("  symbol ");
            sym.append(nm);
            sym.appendCString(": function ");
            if (rest.byteIndexOf(sym) == String.notFound())
                continue;
            tail.append(InlineBodies.inlineOnly(InlineBodies.renumber((String*)funcs.get(i), map, (u32)0)));
            }
        if (tail.byteLength() == (u32)0)
            return irText;
        // Before the module's closing brace, its last line.
        u32 end = rest.byteLength();
        while (end > (u32)0 && rest.byteAt(end - (u32)1) != (u8)'}')
            end = end - (u32)1;
        if (end == (u32)0)
            return irText;
        out.append(rest.substringBytes((u32)0, end - (u32)1));
        out.append(tail);
        out.append(rest.substringFromByte(end - (u32)1));
        return out;
        }

    // The bodies of `m`'s carried functions, as the interface's `bodies`
    // value: {"layouts":[<text>…],"funcs":{<name>:<text>…}}, names sorted;
    // 0 when none qualifies.
    static String* bodiesJson(IRModule* m)
        {
        Array* names = new Array();
        Map* chosen = new Map();
        for (u32 i = (u32)0; i < m.funcs().count(); i = i + (u32)1)
            {
            IRFunc* f = (IRFunc*)m.funcs().get(i);
            if (f.name() == (String*)0 || chosen.get((Hashable*)f.name()) != (Object*)0)
                continue;
            if (!InlineBodies.selfContained(f))
                continue;
            names.add((Object*)f.name());
            chosen.set((Hashable*)f.name(), (Object*)f);
            }
        if (names.count() == (u32)0)
            return (String*)0;
        names.sort();
        // The layouts the bodies name, and the layouts those name, numbered
        // in the order first met.
        Map* map = new Map();
        Array* order = new Array();
        Array* work = new Array();
        Array* texts = new Array();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* t = ((IRFunc*)chosen.get((Hashable*)names.get(i))).text();
            texts.add((Object*)t);
            work.addAll(InlineBodies.aggRefs(t));
            }
        while (work.count() > (u32)0)
            {
            u32 v = ((Number*)work.get((u32)0)).asU32();
            work.removeAt((u32)0);
            String* key = String.withU32(v);
            if (map.get((Hashable*)key) != (Object*)0 || v >= m.layouts().count())
                continue;
            map.set((Hashable*)key, (Object*)Number.withU32(order.count()));
            order.add((Object*)Number.withU32(v));
            work.addAll(InlineBodies.aggRefs(InlineBodies.layoutBody((IRLayout*)m.layouts().get(v), v)));
            }
        String* out = String.withCString("{\"layouts\":[");
        for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
            {
            u32 v = ((Number*)order.get(i)).asU32();
            if (i > (u32)0) out.appendCString(",");
            InlineBodies.jsonString(out, InlineBodies.renumber(InlineBodies.layoutBody((IRLayout*)m.layouts().get(v), v), map, (u32)0));
            }
        out.appendCString("],\"funcs\":{");
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            if (i > (u32)0) out.appendCString(",");
            InlineBodies.jsonString(out, (String*)names.get(i));
            out.appendCString(":");
            InlineBodies.jsonString(out, InlineBodies.renumber((String*)texts.get(i), map, (u32)0));
            }
        out.appendCString("}}");
        return out;
        }
}
