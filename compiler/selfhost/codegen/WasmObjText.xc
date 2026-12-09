// WasmObjText.xc — a function of clang's wasm32 object as the text xcc's
// wasm32 back end writes (#1092).
//
// The back end takes the object clang compiled (the half of a C file xcc does
// not read) into the program it emits: each function is decoded here,
// instruction by instruction, into the same text the back end writes for its
// own, which xcc's assembler (WasmWriter) turns into the module. Where a
// relocation covers an immediate, the immediate is the resolver's: the name a
// call goes to, a data address, a table slot, the global (C's stack pointer
// is xc's $__sp) or the type a call_indirect names. So clang's code is placed
// by the same back end and assembler as xcc's, in one module.
//
// Parameters and locals are named $l<i> and blocks $B<n>, since the
// assembler names both; a branch to the function's own level is a `return`.

#import "Foundation.xc"
#import <WasmObj>
#import "WasmObjDefs.xc"
#import "WasmDefs.xc"
#import <Wasm>

// What the back end decides for the object: names, addresses, slots, types.
// The defaults here are the object's own (each data symbol at its segment's
// written offset), for a standalone module (xtwobj --wat).
class WasmObjResolver
    {
    String* callee(WasmObj* o, u32 sym)
        {
        return String.withFormat("$%s", o.symName((WasmObjSym*)o.syms().get(sym)).cString());
        }
    u32 tableSlot(WasmObj* o, u32 sym)
        {
        return (u32)0;
        }
    u32 dataAddr(WasmObj* o, u32 sym)
        {
        WasmObjSym* s = (WasmObjSym*)o.syms().get(sym);
        if (!s.defined())
            return (u32)0;
        return ((WasmObjSeg*)o.segs().get(s.seg)).offset + s.off;
        }
    // A thread-local's offset in the thread's TLS block (#1235).
    u32 tlsOffset(WasmObj* o, u32 sym)
        {
        return (u32)0;
        }
    String* globalName(WasmObj* o, u32 sym)
        {
        return String.withFormat("$%s", o.symName((WasmObjSym*)o.syms().get(sym)).cString());
        }
    String* typeName(WasmObj* o, u32 type)
        {
        return String.withFormat("$wobj_t%u", type);
        }
    }

class WasmObjText
    {
    WasmObj* _o;
    WasmObjResolver* _r;
    bool _pic;     // a library (--emit-lib): data and table addresses relative to their bases

    // Position-independent text (#1234): a data address is __memory_base
    // plus its offset, a table slot __table_base plus its index, and a
    // relocated load or store offset adds __memory_base to its address.
    void setPic(bool on)
        {
        _pic = on;
        }
    String* _why;
    Map* _names;   // Number(opcode, or 0xFC00 | sub) -> String
    Map* _imms;    // the same key -> Number(WIMM_ kind)
    u32 _pos;
    u32 _blocks;

    void init(WasmObj* o, WasmObjResolver* r)
        {
        _o = o;
        _r = r;
        _names = new Map();
        _imms = new Map();
        // The assembler's own table, inverted, so every name written here is
        // one it reads back.
        WasmWriter* w = new WasmWriter();
        Array* ks = w._ops.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            {
            String* nm = (String*)ks.get(i);
            u32 enc = ((Number*)w._ops.get((Hashable*)nm)).asU32();
            u32 b = enc & (u32)$FF;
            u32 imm = (enc >> (u32)8) & (u32)$FF;
            u32 extra = enc >> (u32)16;
            u32 key = b;
            if (b == (u32)$FC)
                key = (u32)$FC00 | (extra & (u32)$FF);
            else if (b == (u32)$FE)
                key = (u32)$FE00 | (extra & (u32)$FF);
            else if (b == (u32)$FD)
                continue;
            // Two spellings of one opcode: keep the shorter, then the first
            // in order, so the text does not depend on the map's order.
            String* had = (String*)_names.get((Hashable*)Number.withU32(key));
            if (had != (String*)0 && (had.byteLength() < nm.byteLength()
                                      || (had.byteLength() == nm.byteLength() && had.compare(nm) < (i32)0)))
                continue;
            _names.set((Hashable*)Number.withU32(key), (Object*)nm);
            _imms.set((Hashable*)Number.withU32(key), (Object*)Number.withU32(imm));
            }
        }

    String* why(void) { return _why; }

    bool fail(string why)
        {
        if (_why == (String*)0)
            _why = String.withFormat("%s (byte %u of the object)", why, _pos);
        return false;
        }

    // ── the cursor (as WasmObj's, over the same bytes) ──────────────────
    u32 u8At(void)
        {
        u32 b = (u32)_o.bytes()[_pos];
        _pos = _pos + (u32)1;
        return b;
        }

    u32 uleb(void)
        {
        u32 r = (u32)0;
        u32 shift = (u32)0;
        while (true)
            {
            u32 b = u8At();
            r = r | ((b & (u32)$7F) << shift);
            if ((b & (u32)$80) == (u32)0)
                return r;
            shift = shift + (u32)7;
            }
        return r;
        }

    i64 sleb(void)
        {
        i64 r = (i64)0;
        u32 shift = (u32)0;
        u32 b = (u32)0;
        while (true)
            {
            b = u8At();
            r = r | ((i64)(b & (u32)$7F) << (i64)shift);
            shift = shift + (u32)7;
            if ((b & (u32)$80) == (u32)0)
                break;
            }
        if (shift < (u32)64 && (b & (u32)$40) != (u32)0)
            r = r | (i64)((u64)$FFFFFFFFFFFFFFFF << (u64)shift);
        return r;
        }

    static string valName(u32 t)
        {
        if (t == (u32)$7F) return "i32";
        if (t == (u32)$7E) return "i64";
        if (t == (u32)$7D) return "f32";
        if (t == (u32)$7C) return "f64";
        return "?";
        }

    // A function type as the back end's import and type forms write it.
    String* signature(WasmObjType* t)
        {
        String* s = String.withCString("");
        for (u32 i = (u32)0; i < t.params.count(); i = i + (u32)1)
            s.appendFormat(" (param %s)", WasmObjText.valName(((Number*)t.params.get(i)).asU32()));
        for (u32 i = (u32)0; i < t.results.count(); i = i + (u32)1)
            s.appendFormat(" (result %s)", WasmObjText.valName(((Number*)t.results.get(i)).asU32()));
        return s;
        }

    // A float as the assembler reads one exactly (WasmWriter.hexFloatBits):
    // its whole mantissa in hex and a binary exponent, `0x<m>p<e>`; zero,
    // infinity and NaN by name (a NaN's payload is not kept, as the back
    // end's own constants do not keep it).
    static String* floatText(u64 sign, i32 ef, u64 frac, i32 efMax, i32 bias, u32 fracBits)
        {
        String* s = String.withCString(sign != (u64)0 ? "-" : "");
        if (ef == efMax)
            {
            s.appendCString(frac == (u64)0 ? "inf" : "nan");
            return s;
            }
        if (ef == (i32)0 && frac == (u64)0)
            {
            s.appendCString("0x0p+0");
            return s;
            }
        u64 mant = frac;
        i32 e = (i32)1 - bias - (i32)fracBits;
        if (ef != (i32)0)
            {
            mant = frac | ((u64)1 << (u64)fracBits);
            e = ef - bias - (i32)fracBits;
            }
        s.appendFormat("0x%llxp%d", mant, e);
        return s;
        }

    // A data segment's bytes as a WAT string, with each R_WASM_*_I32
    // relocation in them filled in from the resolver.
    String* dataText(WasmObjSeg* g)
        {
        u8* b = new u8[g.len + (u32)1];
        for (u32 i = (u32)0; i < g.len; i = i + (u32)1)
            b[i] = _o.bytes()[g.start + i];
        for (u32 i = (u32)0; i < _o.dataRelocs().count(); i = i + (u32)1)
            {
            WasmObjReloc* rl = (WasmObjReloc*)_o.dataRelocs().get(i);
            if (rl.at < g.start || rl.at >= g.start + g.len)
                continue;
            u32 v = (u32)0;
            if (rl.type == (u32)WOBJ_R_MEMORY_ADDR_I32)
                v = _r.dataAddr(_o, rl.index) + (u32)rl.addend;
            else if (rl.type == (u32)WOBJ_R_TABLE_INDEX_I32)
                v = _r.tableSlot(_o, rl.index);
            else
                continue;
            u32 at = rl.at - g.start;
            for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                b[at + k] = (u8)((v >> ((u32)8 * k)) & (u32)$FF);
            }
        String* t = String.withCString("\"");
        for (u32 i = (u32)0; i < g.len; i = i + (u32)1)
            t.appendFormat("\\%02x", (u32)b[i]);
        t.appendCString("\"");
        delete b;
        return t;
        }

    // The label a branch of `depth` names, or 0 for the function's own.
    String* label(Array* labels, u32 depth)
        {
        if (depth >= labels.count())
            return (String*)0;
        return (String*)labels.get(labels.count() - (u32)1 - depth);
        }

    // ── a function ───────────────────────────────────────────────────────
    // Defined function `def` (0-based among the object's defined ones) as
    // `(func <name> …)`, or 0 with why().
    String* function(u32 def, String* name, string exportAs)
        {
        WasmObjFunc* f = (WasmObjFunc*)_o.funcs().get(def);
        WasmObjType* t = (WasmObjType*)_o.types().get(f.type);
        String* out = String.withFormat("  (func %s", name.cString());
        if (exportAs != (string)0)
            out.appendFormat(" (export \"%s\")", exportAs);
        u32 nl = (u32)0;
        for (u32 i = (u32)0; i < t.params.count(); i = i + (u32)1)
            {
            out.appendFormat(" (param $l%u %s)", nl, WasmObjText.valName(((Number*)t.params.get(i)).asU32()));
            nl = nl + (u32)1;
            }
        for (u32 i = (u32)0; i < t.results.count(); i = i + (u32)1)
            out.appendFormat(" (result %s)", WasmObjText.valName(((Number*)t.results.get(i)).asU32()));
        out.appendCString("\n");
        _pos = f.start;
        u32 groups = uleb();
        for (u32 g = (u32)0; g < groups; g = g + (u32)1)
            {
            u32 c = uleb();
            u32 ty = u8At();
            for (u32 k = (u32)0; k < c; k = k + (u32)1)
                {
                out.appendFormat("    (local $l%u %s)\n", nl, WasmObjText.valName(ty));
                nl = nl + (u32)1;
                }
            }
        // A relocated store's value, held while its address takes the base.
        if (_pic)
            out.appendCString("    (local $pic_i32 i32) (local $pic_i64 i64) (local $pic_f32 f32) (local $pic_f64 f64)\n");
        bool hasResult = t.results.count() > (u32)0;
        Array* labels = new Array();
        while (_pos < f.end && _why == (String*)0)
            {
            u32 at = _pos;
            u32 op = u8At();
            // The body's last `end` closes the function: the `)` does that.
            if (op == (u32)$0B && labels.count() == (u32)0)
                {
                if (_pos != f.end)
                    fail("code after the function's end");
                break;
                }
            if (!instruction(op, at, labels, hasResult, out))
                return (String*)0;
            }
        if (_why != (String*)0)
            return (String*)0;
        out.appendCString("  )\n");
        return out;
        }

    // One instruction; false (with why) when it is one the decoder does not take.
    bool instruction(u32 op, u32 at, Array* labels, bool hasResult, String* out)
        {
        if (op == (u32)$02 || op == (u32)$03 || op == (u32)$04)
            {
            u32 bt = u8At();
            _blocks = _blocks + (u32)1;
            String* nm = String.withFormat("$B%u", _blocks);
            labels.add((Object*)nm);
            string kw = op == (u32)$02 ? "block" : (op == (u32)$03 ? "loop" : "if");
            if (bt == (u32)$40)
                out.appendFormat("    %s %s\n", kw, nm.cString());
            else if (bt == (u32)$7F || bt == (u32)$7E || bt == (u32)$7D || bt == (u32)$7C)
                out.appendFormat("    %s %s (result %s)\n", kw, nm.cString(), WasmObjText.valName(bt));
            else
                {
                // A type index (multi-value), an s33 whose first byte is bt.
                u32 ti = bt & (u32)$7F;
                u32 sh = (u32)7;
                u32 b = bt;
                while ((b & (u32)$80) != (u32)0)
                    {
                    b = u8At();
                    ti = ti | ((b & (u32)$7F) << sh);
                    sh = sh + (u32)7;
                    }
                if (ti >= _o.types().count())
                    return fail("a block typed by a type the object does not have");
                out.appendFormat("    %s %s (type %s)\n", kw, nm.cString(), _r.typeName(_o, ti).cString());
                }
            return true;
            }
        if (op == (u32)$05)
            {
            out.appendCString("    else\n");
            return true;
            }
        if (op == (u32)$0B)
            {
            labels.removeAt(labels.count() - (u32)1);
            out.appendCString("    end\n");
            return true;
            }
        if (op == (u32)$0C || op == (u32)$0D)
            {
            u32 d = uleb();
            String* l = label(labels, d);
            if (l != (String*)0)
                {
                out.appendFormat("    %s %s\n", op == (u32)$0C ? "br" : "br_if", l.cString());
                return true;
                }
            // To the function's own level: its return.
            if (op == (u32)$0C)
                {
                out.appendCString("    return\n");
                return true;
                }
            if (hasResult)
                return fail("a br_if to the function's level with a result");
            out.appendCString("    if\n    return\n    end\n");
            return true;
            }
        if (op == (u32)$0E)
            {
            u32 c = uleb();
            out.appendCString("    br_table");
            for (u32 i = (u32)0; i <= c; i = i + (u32)1)
                {
                String* l = label(labels, uleb());
                if (l == (String*)0)
                    return fail("a br_table to the function's level");
                out.appendFormat(" %s", l.cString());
                }
            out.appendCString("\n");
            return true;
            }
        if (op == (u32)$10)
            {
            u32 immAt = _pos;
            u32 fi = uleb();
            WasmObjReloc* r = _o.relocAt(immAt);
            if (r == (WasmObjReloc*)0 || r.type != (u32)WOBJ_R_FUNCTION_INDEX_LEB)
                return fail("a call with no function relocation");
            out.appendFormat("    call %s\n", _r.callee(_o, r.index).cString());
            return true;
            }
        if (op == (u32)$11)
            {
            u32 immAt = _pos;
            u32 ti = uleb();
            WasmObjReloc* r = _o.relocAt(immAt);
            if (r != (WasmObjReloc*)0 && r.type == (u32)WOBJ_R_TYPE_INDEX_LEB)
                ti = r.index;
            uleb();   // the table: 0 (its relocation is the one table)
            out.appendFormat("    call_indirect (type %s)\n", _r.typeName(_o, ti).cString());
            return true;
            }
        if (op == (u32)$20 || op == (u32)$21 || op == (u32)$22)
            {
            u32 li = uleb();
            out.appendFormat("    %s $l%u\n", op == (u32)$20 ? "local.get" : (op == (u32)$21 ? "local.set" : "local.tee"), li);
            return true;
            }
        if (op == (u32)$23 || op == (u32)$24)
            {
            u32 immAt = _pos;
            uleb();
            WasmObjReloc* r = _o.relocAt(immAt);
            if (r == (WasmObjReloc*)0 || r.type != (u32)WOBJ_R_GLOBAL_INDEX_LEB)
                return fail("a global access with no global relocation");
            out.appendFormat("    %s %s\n", op == (u32)$23 ? "global.get" : "global.set", _r.globalName(_o, r.index).cString());
            return true;
            }
        if (op == (u32)$3F || op == (u32)$40)
            {
            u8At();
            out.appendFormat("    %s\n", op == (u32)$3F ? "memory.size" : "memory.grow");
            return true;
            }
        if (op == (u32)$41)
            {
            u32 immAt = _pos;
            i64 v = sleb();
            WasmObjReloc* r = _o.relocAt(immAt);
            if (r != (WasmObjReloc*)0)
                {
                if (r.type == (u32)WOBJ_R_MEMORY_ADDR_SLEB || r.type == (u32)WOBJ_R_MEMORY_ADDR_LEB)
                    {
                    v = (i64)(_r.dataAddr(_o, r.index) + (u32)r.addend);
                    if (_pic)
                        {
                        out.appendFormat("    global.get $__memory_base\n    i32.const %d\n    i32.add\n", (i32)v);
                        return true;
                        }
                    }
                else if (r.type == (u32)WOBJ_R_TABLE_INDEX_SLEB)
                    {
                    v = (i64)_r.tableSlot(_o, r.index);
                    if (_pic)
                        {
                        out.appendFormat("    global.get $__table_base\n    i32.const %d\n    i32.add\n", (i32)v);
                        return true;
                        }
                    }
                else if (r.type == (u32)WOBJ_R_MEMORY_ADDR_TLS_SLEB)
                    v = (i64)(_r.tlsOffset(_o, r.index) + (u32)r.addend);
                else
                    return fail("an i32.const with an unexpected relocation");
                }
            out.appendFormat("    i32.const %d\n", (i32)v);
            return true;
            }
        if (op == (u32)$42)
            {
            i64 v = sleb();
            out.appendFormat("    i64.const %lld\n", v);
            return true;
            }
        if (op == (u32)$43)
            {
            u8* p = _o.bytes() + _pos;
            u32 bits = (u32)p[0] | ((u32)p[1] << (u32)8) | ((u32)p[2] << (u32)16) | ((u32)p[3] << (u32)24);
            _pos = _pos + (u32)4;
            out.appendFormat("    f32.const %s\n", WasmObjText.floatText((u64)(bits >> (u32)31), (i32)((bits >> (u32)23) & (u32)$FF), (u64)(bits & (u32)$7FFFFF), (i32)$FF, (i32)127, (u32)23).cString());
            return true;
            }
        if (op == (u32)$44)
            {
            u8* p = _o.bytes() + _pos;
            u64 bits = (u64)0;
            for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                bits = bits | ((u64)p[k] << ((u64)8 * (u64)k));
            _pos = _pos + (u32)8;
            out.appendFormat("    f64.const %s\n", WasmObjText.floatText(bits >> (u64)63, (i32)((bits >> (u64)52) & (u64)$7FF), bits & (u64)$FFFFFFFFFFFFF, (i32)$7FF, (i32)1023, (u32)52).cString());
            return true;
            }
        u32 key = op;
        if (op == (u32)$FC)
            key = (u32)$FC00 | uleb();
        else if (op == (u32)$FE)
            {
            key = (u32)$FE00 | uleb();
            if (key == (u32)$FE03)
                {
                u8At();     // atomic.fence: its order byte, 0
                out.appendCString("    atomic.fence\n");
                return true;
                }
            }
        String* nm = (String*)_names.get((Hashable*)Number.withU32(key));
        if (nm == (String*)0)
            return fail(String.withFormat("an instruction the assembler has no name for (0x%x)", key).cString());
        u32 imm = ((Number*)_imms.get((Hashable*)Number.withU32(key))).asU32();
        if (key == (u32)$FC0A)
            {
            u8At();
            u8At();
            }
        else if (key == (u32)$FC0B)
            u8At();
        else if (key == (u32)$3F || key == (u32)$40)
            u8At();     // memory.size, memory.grow: the memory's index
        if (imm == (u32)WIMM_MEMPAIR)
            {
            uleb();   // alignment: the assembler writes the natural one
            u32 immAt = _pos;
            u32 off = uleb();
            WasmObjReloc* r = _o.relocAt(immAt);
            if (r != (WasmObjReloc*)0)
                {
                if (r.type != (u32)WOBJ_R_MEMORY_ADDR_LEB)
                    return fail("a memory offset with an unexpected relocation");
                off = _r.dataAddr(_o, r.index) + (u32)r.addend;
                if (_pic)
                    {
                    // The address operand takes the base; a store's value is
                    // above it on the stack, so it waits in a local.
                    String* vt = nm.substringBytes((u32)0, (u32)3);
                    bool store = nm.contains(String.withCString(".store"));
                    if (store)
                        out.appendFormat("    local.set $pic_%s\n", vt.cString());
                    out.appendCString("    global.get $__memory_base\n    i32.add\n");
                    if (store)
                        out.appendFormat("    local.get $pic_%s\n", vt.cString());
                    }
                }
            if (off != (u32)0)
                out.appendFormat("    %s offset=%u\n", nm.cString(), off);
            else
                out.appendFormat("    %s\n", nm.cString());
            return true;
            }
        if (imm != (u32)WIMM_NONE)
            return fail(String.withFormat("'%s' takes an immediate the decoder does not read", nm.cString()).cString());
        out.appendFormat("    %s\n", nm.cString());
        return true;
        }
    }
