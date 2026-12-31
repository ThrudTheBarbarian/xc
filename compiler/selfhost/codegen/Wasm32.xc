// Wasm32.xc — the wasm32 back end, ported. IR text in, WAT out.
// =========================================================================
//
// self-hosting, wasm stage A. The port of XTWasmBackend: every function is one
// `loop` wrapping a `br_table` on a $pc local, every SSA value gets a wasm
// local, narrow integers live canonicalised in i32 locals, aggregates and
// pinned locals live in a linear-memory shadow frame off $__sp. The ORACLE is
// `xcc-cg-wasm32 -O0` over the same IR text — the WAT must come out byte for
// byte the same (wasm-diff.sh).
//
// The pinned-local / agg-slot address seeds walk their keys in ASCENDING
// value-id order, matching the original's sorted walk (it once enumerated
// an NSMutableDictionary — hash order — and this port briefly simulated
// CFBasicHash to match; the original was fixed instead, per the rule).

#import "Foundation.xc"
#import <Ir>
#import <CgCommon>
#import "IrDefs.xc"
#import <SortStable>
#import <WasmObj>
#import <WasmObjText>
#import "WasmObjDefs.xc"


// ── Per-function emission state ────────────────────────────────────────────
class WasmFnCtx
{
    IRFunc* _fn;
    u32*    _pinnedOff;     // value id -> frame offset, $FFFFFFFF = none
    u32*    _aggSlot;       // value id -> frame offset, $FFFFFFFF = none
    bool*   _declared;      // value id -> has a wasm local (params included)
    u32     _nIds;
    Array*  _pinnedKeys;    // Number@ ids, dictionary INSERTION order
    Array*  _aggKeys;       // Number@ ids, dictionary INSERTION order
    u32     _frameSize;
    bool    _hasSret;

    void init(void)
    {
        _pinnedKeys = new Array();
        _aggKeys = new Array();
        _frameSize = (u32)0;
        _hasSret = false;
        _nIds = (u32)0;
    }

    void sizeTo(u32 n)
    {
        _nIds = n;
        u32 m = n == (u32)0 ? (u32)1 : n;
        _pinnedOff = new u32[m];
        _aggSlot = new u32[m];
        _declared = new bool[m];
        for (u32 i = (u32)0; i < m; i = i + (u32)1) {
            _pinnedOff[i] = (u32)$FFFFFFFF;
            _aggSlot[i] = (u32)$FFFFFFFF;
            _declared[i] = false;
        }
    }

    // NOT named `release` — that is the ARC hook, and ARC would run it a
    // second time at scope exit, double-freeing the raw arrays.
    void dropSlots(void)
    {
        if (_pinnedOff != 0) delete _pinnedOff;
        if (_aggSlot != 0) delete _aggSlot;
        if (_declared != 0) delete _declared;
        _pinnedOff = (u32*)0;
        _aggSlot = (u32*)0;
        _declared = (bool*)0;
    }
}

// ── Structured-emission plan (one per function, -O1+) ─────────────────────
// The dominator-tree relooper's analysis result, the twin of XTWasmCFGPlan:
// successor lists in terminator-operand order, a DFS reverse postorder,
// immediate dominators, natural-loop headers, merge nodes (>= 2 forward
// in-EDGES), and each block's merge-node dominator children in RPO order.
// Every collection is an array walked in a defined order — the original
// enumerates nothing hash-ordered here, so neither does this.
class WasmCFGPlan
{
    u32    _n;
    Array* _succs;        // per block: Array@ of Number@ edge targets
    i32*   _rpoIndex;     // per block, -1 = unreachable
    i32*   _idom;         // per block, -1 = none (entry points at itself)
    bool*  _loopHeader;
    bool*  _mergeNode;
    Array* _mergeKids;    // per block: Array@ of Number@, RPO order

    void init(void)
    {
        _succs = new Array();
        _mergeKids = new Array();
        _n = (u32)0;
    }

    void sizeTo(u32 n)
    {
        _n = n;
        u32 m = n == (u32)0 ? (u32)1 : n;
        _rpoIndex = new i32[m];
        _idom = new i32[m];
        _loopHeader = new bool[m];
        _mergeNode = new bool[m];
        for (u32 i = (u32)0; i < m; i = i + (u32)1) {
            _rpoIndex[i] = (i32)-1;
            _idom[i] = (i32)-1;
            _loopHeader[i] = false;
            _mergeNode[i] = false;
        }
    }

    // NOT named `release` — the WasmFnCtx rule: ARC would run that a second
    // time at scope exit, double-freeing the raw arrays.
    void dropSlots(void)
    {
        if (_rpoIndex != 0) delete _rpoIndex;
        if (_idom != 0) delete _idom;
        if (_loopHeader != 0) delete _loopHeader;
        if (_mergeNode != 0) delete _mergeNode;
        _rpoIndex = (i32*)0;
        _idom = (i32*)0;
        _loopHeader = (bool*)0;
        _mergeNode = (bool*)0;
    }
}

// One of clang's wasm32 objects in a C program (#1092), and what the back
// end decided for it: each function's name (by function index, imports
// first), each data segment's address and each table slot. As the resolver,
// it answers WasmObjText's questions from those and the back end's tables.
class Wasm32CObj : WasmObjResolver
{
    WasmObj* o;
    u32 k;
    Array* fnName;       // String@ by function index (no `$`)
    Array* segBase;      // Number@ by segment
    Map* tableIndex;     // the back end's name -> slot
    Map* symAddr;        // the back end's data name -> address
    Array* indKeys;      // the back end's call_indirect types
    Array* indNames;
    String* err;

    Array* tableOrder;   // the back end's table, in slot order
    Map* synth;          // the names a linker defines (__stack_low …), shared
    Array* aliasNames;   // String@: a further global name of one of its functions
    Array* aliasOf;      // Number@: that function's index

    // A global symbol is the module's one definition of its name (weak ones
    // give way), wherever it is; a local one is this object's own.
    Map* adapter;        // a name xc defines with another signature -> the adapter C calls (shared)
    u32 slotBase;        // the table's first slot: 1 in a program (0 is null), 0 in a library
    Array* tlsOff;       // Number@ by segment: its offset in the TLS block, for a TLS segment
    Map* tlsAddr;        // a global thread-local's name -> its offset in the TLS block (shared)

    u32 tlsOffset(WasmObj* ob, u32 sym)
    {
        WasmObjSym* s = (WasmObjSym*)ob.syms().get(sym);
        if (s.defined() && tlsOff != (Array*)0 && s.seg < tlsOff.count())
            return ((Number*)tlsOff.get(s.seg)).asU32() + s.off;
        Object* a = tlsAddr == (Map*)0 ? (Object*)0 : tlsAddr.get((Hashable*)ob.symName(s));
        if (a == (Object*)0) {
            if (err == (String*)0) err = String.withFormat("C code reads the thread-local '%s', which nothing defines", ob.symName(s).cString());
            return (u32)0;
        }
        return ((Number*)a).asU32();
    }

    String* nameOf(WasmObj* ob, WasmObjSym* s)
    {
        if (!s.local() && !s.defined() && adapter != (Map*)0) {
            String* a = (String*)adapter.get((Hashable*)ob.symName(s));
            if (a != (String*)0) return a;
        }
        if (!s.local()) return ob.symName(s);
        return (String*)fnName.get(s.index);
    }
    String* callee(WasmObj* ob, u32 sym)
    {
        return String.withFormat("$%s", nameOf(ob, (WasmObjSym*)ob.syms().get(sym)).cString());
    }
    // A function whose address is taken gets a slot when first asked for.
    u32 tableSlot(WasmObj* ob, u32 sym)
    {
        String* nm = nameOf(ob, (WasmObjSym*)ob.syms().get(sym));
        Object* n = tableIndex.get((Hashable*)nm);
        if (n == (Object*)0) {
            n = (Object*)Number.with(tableOrder.count() + slotBase);
            tableIndex.set((Hashable*)nm, n);
            tableOrder.add((Object*)nm);
        }
        return ((Number*)n).asU32();
    }
    u32 dataAddr(WasmObj* ob, u32 sym)
    {
        WasmObjSym* s = (WasmObjSym*)ob.syms().get(sym);
        if (s.defined() && s.local())
            return ((Number*)segBase.get(s.seg)).asU32() + s.off;
        Object* a = symAddr.get((Hashable*)ob.symName(s));
        if (a == (Object*)0) a = synth.get((Hashable*)ob.symName(s));
        if (a == (Object*)0) {
            if (err == (String*)0) err = String.withFormat("C code reads '%s', which nothing defines", ob.symName(s).cString());
            return (u32)0;
        }
        return ((Number*)a).asU32();
    }
    String* globalName(WasmObj* ob, u32 sym)
    {
        WasmObjSym* gs = (WasmObjSym*)ob.syms().get(sym);
        // A global the object defines: its own, named for this object.
        if (gs.defined() && gs.index >= ob.importGlobals())
            return String.withFormat("$wobj%u$g%u", k, gs.index - ob.importGlobals());
        String* nm = ob.symName(gs);
        // C's stack pointer is xc's: one shadow stack.
        if (nm.equals(String.withCString("__stack_pointer")))
            return String.withCString("$__sp");
        // The thread's TLS block, and the block's size and alignment (#1235).
        if (nm.equals(String.withCString("__tls_base")) || nm.equals(String.withCString("__tls_size"))
            || nm.equals(String.withCString("__tls_align")))
            return String.withFormat("$%s", nm.cString());
        if (err == (String*)0) err = String.withFormat("C code uses the global '%s'", nm.cString());
        return String.withCString("$__sp");
    }
    String* typeName(WasmObj* ob, u32 type)
    {
        WasmObjText* tx = new WasmObjText(ob, (WasmObjResolver*)self);
        String* key = tx.signature((WasmObjType*)ob.types().get(type)).trimmed();
        for (u32 i = (u32)0; i < indKeys.count(); i = i + (u32)1)
            if (((String*)indKeys.get(i)).equals(key))
                return String.withFormat("$%s", ((String*)indNames.get(i)).cString());
        String* name = String.withFormat("it%lu", indKeys.count());
        indKeys.add((Object*)key);
        indNames.add((Object*)name);
        return String.withFormat("$%s", name.cString());
    }
}

class Wasm32
{
    IRModule* _m;
    Map*      _symByName;       // name -> IRSymbol@
    Map*      _symAddr;         // name -> Number@ linear address
    Array*    _constAddr;       // Number@ addr or (Object*)0 per constant id
    u32       _dataEnd;
    u64       _dataOver;   // the data's end when it passed 4 GB and _dataEnd wrapped (#1739)
    // The layout of an app's linear memory, low to high (as the reference):
    //   [0, 0x10000)            never used: an address below it is a class id
    //   [0x10000, +_stackSize)  the shadow stack; a frame push below
    //                           $__stack_low traps
    //   static data             up to $__data_end
    //   library data            placed by the loader, from $__data_end up
    //   heap                    from $__heap_base, growing on demand
    // _heapBase is the end of the data (threaded: of the runtime words after
    // it) on 64 KiB. An app that links libraries exports $__heap_base
    // mutable, and the loader moves it above the last library's data.
    u32       _heapBase;
    u32       _stackSize;       // --stack-size, on 16; 1 MiB by default
    Array*    _dataSegs;        // String@
    Map*      _importSigs;      // name -> String@ "(param i32) (result i32)"
    Array*    _importNames;     // String@, insertion order (sorted at print)
    Map*      _importPkg;       // name -> String@ package
    bool      _fatalImport;     // a C-variadic import was called (task #34)

    bool fatalImport(void) { return _fatalImport; }
    Array*    _cObjs;           // Wasm32CObj@: clang's objects of a C program (#1092)
    Array*    _cImportNames;    // a library's C imports (the app supplies them, #1234)
    Set*      _cExport;         // C names the app exports for its libraries' C code (#1234)
    bool      _forceCHeap;      // a library calls malloc and the rest: the app's C heap, exported
    Map*      _cAdapter;        // a name xc defines with another wasm signature than C calls it with -> "__c_<name>"
    Array*    _cAdapterOut;     // the adapters' text, emitted after the C functions
    u32       _cTlsSize;        // C's thread-locals: the TLS block's size (#1235)
    u32       _cTlsAlign;
    u32       _cTlsTemplate;    // where the block's initial image is
    u32       _cTlsMain;        // the main thread's block
    Map*      _cTlsAddr;        // a global thread-local's name -> its offset in the block
    Map*      _cSynth;          // what wasm-ld would define for C: __stack_low, __heap_base, …
    Map*      _cWinner;         // a C global name -> the object whose definition the module takes
    Map*      _importField;     // name -> the field it is imported as, where that differs (C's WASI imports)
    bool      _cNeedsTable;     // a C object calls through the table

    // One of clang's wasm32 objects, taken into the module this back end
    // emits (#1092): its functions decoded into the module's text, its data
    // placed after xc's, its address-taken functions in the one table.
    void addCObject(WasmObj* o)
    {
        if (_cObjs == (Array*)0) _cObjs = new Array();
        Wasm32CObj* c = new Wasm32CObj();
        c.o = o;
        c.k = _cObjs.count();
        _cObjs.add((Object*)c);
    }

    // The C library's allocator, over xc's one heap (#1092): wasi-libc's own
    // (dlmalloc) is never linked, since every name it defines is here.
    static Array* cHeapNames(void)
    {
        String* all = String.withCString("malloc free calloc realloc posix_memalign aligned_alloc "
                                         "malloc_usable_size __libc_malloc __libc_free __libc_calloc");
        return all.splitOnByte((u8)' ');
    }

    // Each block is one of xc's (_xtc_alloc, zeroed, no destructor) of n +
    // align + 8 bytes; the pointer handed out is aligned inside it, with the
    // block's address in the word below it and the size asked for in the
    // word below that. 16 is the alignment malloc gives, as wasi-libc's does.
    void emitCHeap(String* out)
    {
        String* h = String.withCString("");
        h.appendCString(
        "  (func $__c_alloc (param $n i32) (param $al i32) (result i32)\n"
        "    (local $raw i32) (local $u i32)\n"
        "    local.get $n\n    i32.const -65536\n    i32.ge_u\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    i32.const 1\n"
        "    local.get $n\n    local.get $al\n    i32.add\n    i32.const 8\n    i32.add\n"
        "    i32.const 0\n    call $_xtc_alloc\n    local.tee $raw\n    i32.eqz\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    local.get $raw\n    i32.const 8\n    i32.add\n    local.get $al\n    i32.add\n"
        "    i32.const 1\n    i32.sub\n    i32.const 0\n    local.get $al\n    i32.sub\n    i32.and\n"
        "    local.set $u\n"
        "    local.get $u\n    i32.const 4\n    i32.sub\n    local.get $raw\n    i32.store\n"
        "    local.get $u\n    i32.const 8\n    i32.sub\n    local.get $n\n    i32.store\n"
        "    local.get $u\n  )\n"
        "  (func $malloc (param $n i32) (result i32)\n"
        "    local.get $n\n    i32.const 16\n    call $__c_alloc\n  )\n"
        "  (func $__libc_malloc (param $n i32) (result i32)\n"
        "    local.get $n\n    call $malloc\n  )\n"
        "  (func $free (param $p i32)\n"
        "    local.get $p\n    i32.eqz\n    if\n      return\n    end\n"
        "    local.get $p\n    i32.const 4\n    i32.sub\n    i32.load\n    call $_xtc_dealloc\n  )\n"
        "  (func $__libc_free (param $p i32)\n"
        "    local.get $p\n    call $free\n  )\n"
        "  (func $calloc (param $a i32) (param $b i32) (result i32)\n"
        "    local.get $a\n    i64.extend_i32_u\n    local.get $b\n    i64.extend_i32_u\n    i64.mul\n"
        "    i64.const 4294967295\n    i64.gt_u\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    local.get $a\n    local.get $b\n    i32.mul\n    call $malloc\n  )\n"
        "  (func $__libc_calloc (param $a i32) (param $b i32) (result i32)\n"
        "    local.get $a\n    local.get $b\n    call $calloc\n  )\n"
        "  (func $malloc_usable_size (param $p i32) (result i32)\n"
        "    local.get $p\n    i32.eqz\n    if\n      i32.const 0\n      return\n    end\n"
        "    local.get $p\n    i32.const 8\n    i32.sub\n    i32.load\n  )\n"
        "  (func $realloc (param $p i32) (param $n i32) (result i32)\n"
        "    (local $q i32) (local $old i32)\n"
        "    local.get $p\n    i32.eqz\n"
        "    if\n      local.get $n\n      call $malloc\n      return\n    end\n"
        "    local.get $n\n    call $malloc\n    local.tee $q\n    i32.eqz\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    local.get $p\n    call $malloc_usable_size\n    local.set $old\n"
        "    local.get $q\n    local.get $p\n"
        "    local.get $old\n    local.get $n\n    local.get $old\n    local.get $n\n    i32.lt_u\n    select\n"
        "    memory.copy\n"
        "    local.get $p\n    call $free\n"
        "    local.get $q\n  )\n"
        "  (func $aligned_alloc (param $al i32) (param $n i32) (result i32)\n"
        "    local.get $al\n    i32.const 16\n    i32.lt_u\n"
        "    if\n      i32.const 16\n      local.set $al\n    end\n"
        "    local.get $al\n    local.get $al\n    i32.const 1\n    i32.sub\n    i32.and\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    local.get $n\n    local.get $al\n    call $__c_alloc\n  )\n"
        "  (func $posix_memalign (param $pp i32) (param $al i32) (param $n i32) (result i32)\n"
        "    (local $q i32)\n"
        "    local.get $al\n    i32.const 4\n    i32.lt_u\n"
        "    local.get $al\n    local.get $al\n    i32.const 1\n    i32.sub\n    i32.and\n    i32.or\n"
        "    if\n      i32.const 28\n      return\n    end\n"
        "    local.get $al\n    local.get $n\n    call $aligned_alloc\n    local.tee $q\n    i32.eqz\n"
        "    if\n      i32.const 48\n      return\n    end\n"
        "    local.get $pp\n    local.get $q\n    i32.store\n"
        "    i32.const 0\n  )\n");
        // The names an app's libraries call, exported (#1234).
        Array* hn = Wasm32.cHeapNames();
        for (u32 i = (u32)0; i < hn.count(); i = i + (u32)1) {
            String* nm = (String*)hn.get(i);
            if (!cExported(nm)) continue;
            h = h.replacing(String.withFormat("(func $%s (", nm.cString()),
                            String.withFormat("(func $%s (export \"%s\") (", nm.cString(), nm.cString()));
        }
        out.append(h);
    }

    // C code calling a function xc defines with another wasm signature (xc's
    // memcpy takes a 64-bit size, C's size_t is 32 bits on wasm32): C's
    // calls go through an adapter with C's signature that widens (zero
    // extends) or wraps each argument and the result to xc's types.
    void cObjAdapters()
    {
        _cAdapter = new Map();
        _cAdapterOut = new Array();
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            c.adapter = _cAdapter;
            c.slotBase = _emitLib ? (u32)0 : (u32)1;
            WasmObj* o = c.o;
            u32 seen = (u32)0;
            for (u32 i = (u32)0; i < o.imports().count(); i = i + (u32)1) {
                WasmObjImport* im = (WasmObjImport*)o.imports().get(i);
                if (im.kind != (u32)0) continue;
                String* nm = (String*)c.fnName.get(seen);
                seen = seen + (u32)1;
                if (_cAdapter.get((Hashable*)nm) != (Object*)0) continue;
                IRSymbol* xs = symbolNamed(nm);
                if (xs == 0 || !isDefined(nm) || xs.signature() == (String*)0) continue;
                WasmObjType* ct = (WasmObjType*)o.types().get(im.type);
                Array* xp = new Array();
                Array* xr = new Array();
                Wasm32.sigTypes(signatureFromShellSig(xs.signature()), xp, xr);
                if (xp.count() != ct.params.count() || xr.count() != ct.results.count()) continue;
                bool same = true;
                for (u32 q = (u32)0; q < xp.count(); q = q + (u32)1)
                    if (!((String*)xp.get(q)).equals(String.withCString(WasmObjText.valName(((Number*)ct.params.get(q)).asU32())))) same = false;
                for (u32 q = (u32)0; q < xr.count(); q = q + (u32)1)
                    if (!((String*)xr.get(q)).equals(String.withCString(WasmObjText.valName(((Number*)ct.results.get(q)).asU32())))) same = false;
                if (same) continue;
                String* an = String.withFormat("__c_%s", nm.cString());
                _cAdapter.set((Hashable*)nm, (Object*)an);
                defineFn(an);
                String* f = String.withFormat("  (func $%s", an.cString());
                for (u32 q = (u32)0; q < ct.params.count(); q = q + (u32)1)
                    f.appendFormat(" (param $a%u %s)", q, WasmObjText.valName(((Number*)ct.params.get(q)).asU32()));
                for (u32 q = (u32)0; q < ct.results.count(); q = q + (u32)1)
                    f.appendFormat(" (result %s)", WasmObjText.valName(((Number*)ct.results.get(q)).asU32()));
                f.appendCString("\n");
                for (u32 q = (u32)0; q < ct.params.count(); q = q + (u32)1) {
                    f.appendFormat("    local.get $a%u\n", q);
                    f.append(Wasm32.convertVal(String.withCString(WasmObjText.valName(((Number*)ct.params.get(q)).asU32())), (String*)xp.get(q)));
                }
                f.appendFormat("    call $%s\n", nm.cString());
                for (u32 q = (u32)0; q < xr.count(); q = q + (u32)1)
                    f.append(Wasm32.convertVal((String*)xr.get(q), String.withCString(WasmObjText.valName(((Number*)ct.results.get(q)).asU32()))));
                f.appendCString("  )\n");
                _cAdapterOut.add((Object*)f);
            }
        }
    }

    // The value types of a `(param T) … (result T)` signature.
    static void sigTypes(String* sig, Array* params, Array* results)
    {
        Array* w = sig.splitOnByte((u8)' ');
        for (u32 i = (u32)0; i + (u32)1 < w.count(); i = i + (u32)1) {
            String* k = (String*)w.get(i);
            String* t = ((String*)w.get(i + (u32)1)).trimmed();
            if (t.hasSuffix(String.withCString(")"))) t = t.substringBytes((u32)0, t.byteLength() - (u32)1);
            if (k.equals(String.withCString("(param"))) params.add((Object*)t);
            else if (k.equals(String.withCString("(result"))) results.add((Object*)t);
        }
    }

    // An integer value from one wasm type to another: zero-extended, or
    // wrapped; nothing when they are the same.
    static String* convertVal(String* from, String* to)
    {
        if (from.equals(to)) return String.withCString("");
        if (from.equals(String.withCString("i32")) && to.equals(String.withCString("i64")))
            return String.withCString("    i64.extend_i32_u\n");
        if (from.equals(String.withCString("i64")) && to.equals(String.withCString("i32")))
            return String.withCString("    i32.wrap_i64\n");
        return String.withCString("    unreachable\n");
    }

    // Whether the vararg pack buffer is per thread: a threaded program that has one.
    bool threadVaBuf()
    {
        return _threaded && _vaBufSize > (u32)0 && _symAddr != (Map*)0
            && _symAddr.get((Hashable*)String.withCString("__xtc_va_buf")) != (Object*)0;
    }

    // Whether the module's C side defines this global name.
    bool cDefines(String* nm)
    {
        return _cWinner != (Map*)0 && _cWinner.get((Hashable*)nm) != (Object*)0;
    }

    bool cWins(String* nm, u32 k)
    {
        Number* w = _cWinner == (Map*)0 ? (Number*)0 : (Number*)_cWinner.get((Hashable*)nm);
        return w != (Number*)0 && (w.asU32() & (u32)$7FFFFFFF) == k;
    }

    // f (a function's text, from its leading newline) with every
    // ` (export "...")` of its header line taken out.
    static String* withoutHeaderExports(String* f)
    {
        u32 he = (u32)1;
        while (he < f.byteLength() && f.byteAt(he) != (u8)10)
            he = he + (u32)1;
        String* hdr = f.substringBytes((u32)0, he);
        String* key = String.withCString(" (export \"");
        String* r = String.withCString("");
        u32 i = (u32)0;
        while (i < hdr.byteLength()) {
            if (i + key.byteLength() <= hdr.byteLength() && hdr.substringBytes(i, key.byteLength()).equals(key)) {
                u32 j = i + key.byteLength();
                while (j < hdr.byteLength() && hdr.byteAt(j) != (u8)34)
                    j = j + (u32)1;
                i = j + (u32)2;   // past the closing quote and parenthesis
                continue;
            }
            r.appendByte(hdr.byteAt(i));
            i = i + (u32)1;
        }
        r.append(f.substringFromByte(he));
        return r;
    }

    // _xtc_alloc and _xtc_free are exported in every module, linked with
    // libraries or not: the loader allocates a Mutex's word, a thread's
    // stack and other runtime objects from the program's heap (#2165).
    // An app linking libraries (#1234): a C function a library imports, to
    // export when the app's C side defines it; the C heap if a library needs it.
    void addCExport(String* name)
    {
        if (_cExport == (Set*)0) _cExport = new Set();
        _cExport.add((Hashable*)name);
        Array* hn = Wasm32.cHeapNames();
        for (u32 i = (u32)0; i < hn.count(); i = i + (u32)1)
            if (((String*)hn.get(i)).equals(name)) _forceCHeap = true;
    }

    bool cExported(String* name)
    {
        return _cExport != (Set*)0 && _cExport.contains((Hashable*)name);
    }

    // Whether the module this back end is set to emit starts threads: its C
    // is then built for wasm32-wasip1-threads and links that libc (#1235).
    bool startsThreads(IRModule* mod)
    {
        bool safeArc = _arcOverride >= (i32)0 ? _arcOverride != (i32)0 : CgCommon.spawnsThreads(mod);
        return safeArc && !_emitLib && !_linkLibs;
    }

    // Whether this module has a C side: C objects, or a C heap libraries use.
    bool hasCSide(void)
    {
        // A threaded program's too: its heap is xc's thread-safe one (#1235).
        return (_cObjs != (Array*)0 || _forceCHeap) && !_emitLib;
    }

    void cObjFail(String* why)
    {
        Stdio.printf("xcc-cg-wasm32: error: %s\n", why.cString());
        _fatalImport = true;
    }

    // Each C function's name in the module (a global one keeps its own, a
    // static one is made unique to its object), defined so xcc's calls reach
    // it. An address-taken one gets its table slot, after xcc's, when a
    // relocation first asks for it (Wasm32CObj.tableSlot).
    void cObjNames()
    {
        // The definition each global name has in the module: xc's, else a
        // strong one, else the first weak one; two strong ones are an error.
        // The names wasm-ld defines that C code reads: the stack's ends and
        // where data starts now; the heap's base and data's end once known.
        _cSynth = new Map();
        u32 dataStart = (u32)$10000 + _stackSize;
        _cSynth.set((Hashable*)String.withCString("__stack_low"), (Object*)Number.with((u32)$10000));
        _cSynth.set((Hashable*)String.withCString("__stack_high"), (Object*)Number.with(dataStart));
        _cSynth.set((Hashable*)String.withCString("__global_base"), (Object*)Number.with(dataStart));
        _cSynth.set((Hashable*)String.withCString("__dso_handle"), (Object*)Number.with(dataStart));
        _cSynth.set((Hashable*)String.withCString("__wasm_first_page_end"), (Object*)Number.with((u32)$10000));
        // A library's C heap is the app's (its malloc and free, imported).
        if (hasCSide()) {
            Array* hn = Wasm32.cHeapNames();
            for (u32 i = (u32)0; i < hn.count(); i = i + (u32)1)
                defineFn((String*)hn.get(i));
        }
        Map* winner = new Map();     // name -> Number(object k), or -1 for xc's
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            for (u32 i = (u32)0; i < c.o.syms().count(); i = i + (u32)1) {
                WasmObjSym* s = (WasmObjSym*)c.o.syms().get(i);
                if ((s.kind != (u32)WOBJ_SYM_FUNCTION && s.kind != (u32)WOBJ_SYM_DATA) || !s.defined() || s.local()) continue;
                String* nm = c.o.symName(s);
                if (s.kind == (u32)WOBJ_SYM_FUNCTION && isDefined(nm)) {
                    if (!s.weak())
                        cObjFail(String.withFormat("'%s' is defined twice, in C and in xc", nm.cString()));
                    continue;
                }
                Number* w = (Number*)winner.get((Hashable*)nm);
                if (w == (Number*)0) {
                    winner.set((Hashable*)nm, (Object*)Number.with(ci | (s.weak() ? (u32)$80000000 : (u32)0)));
                } else if ((w.asU32() & (u32)$80000000) != (u32)0 && !s.weak()) {
                    winner.set((Hashable*)nm, (Object*)Number.with(ci));
                } else if ((w.asU32() & (u32)$80000000) == (u32)0 && !s.weak()) {
                    cObjFail(String.withFormat("'%s' is defined twice in the program's C code", nm.cString()));
                }
            }
        }
        _cWinner = winner;
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            WasmObj* o = c.o;
            c.tableIndex = _fnTableIndex;
            c.symAddr = _symAddr;
            c.indKeys = _indirectKeys;
            c.indNames = _indirectNames;
            c.tableOrder = _fnTableOrder;
            c.synth = _cSynth;
            c.adapter = _cAdapter;
            c.fnName = new Array();
            c.aliasNames = new Array();
            c.aliasOf = new Array();
            Map* named = new Map();     // function index -> true, once it has its name
            u32 nf = o.importFuncs() + o.funcs().count();
            for (u32 i = (u32)0; i < nf; i = i + (u32)1)
                c.fnName.add((Object*)String.withFormat("wobj%u$f%u", c.k, i));
            for (u32 i = (u32)0; i < o.syms().count(); i = i + (u32)1) {
                WasmObjSym* s = (WasmObjSym*)o.syms().get(i);
                if (s.kind != (u32)WOBJ_SYM_FUNCTION) continue;
                String* nm = o.symName(s);
                if (!s.defined()) {
                    c.fnName.set(s.index, (Object*)nm);
                    continue;
                }
                // A static function, and a global one another definition
                // overrides, get names of their own in the module.
                bool own = s.local() || !cWins(nm, ci);
                String* emitted = own ? String.withFormat("wobj%u$%s", c.k, nm.cString()) : nm;
                Number* key = Number.with(s.index);
                if (named.get((Hashable*)key) == (Object*)0) {
                    named.set((Hashable*)key, (Object*)key);
                    c.fnName.set(s.index, (Object*)emitted);
                    defineFn(emitted);
                } else if (!own) {
                    // A second global name of the same function (an alias,
                    // as musl's weak_alias): a function forwarding to it.
                    c.aliasNames.add((Object*)nm);
                    c.aliasOf.add((Object*)key);
                    defineFn(nm);
                }
            }
        }
    }

    // C's data after xcc's, each segment on its alignment; its bytes (with
    // the data relocations filled in) as data segments. A .bss segment takes
    // its room and writes nothing: linear memory starts zeroed.
    void cObjPlaceData()
    {
        _cTlsSize = (u32)0;
        _cTlsAlign = (u32)1;
        _cTlsAddr = new Map();
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            c.segBase = new Array();
            c.tlsOff = new Array();
            c.tlsAddr = _cTlsAddr;
            for (u32 i = (u32)0; i < c.o.segs().count(); i = i + (u32)1) {
                WasmObjSeg* g = (WasmObjSeg*)c.o.segs().get(i);
                // A TLS segment is placed in the TLS template below.
                if ((g.flags & (u32)2) != (u32)0) {
                    u32 al = g.align == (u32)0 ? (u32)1 : g.align;
                    if (al > _cTlsAlign) _cTlsAlign = al;
                    _cTlsSize = Wasm32.alignUp(_cTlsSize, al);
                    c.tlsOff.add((Object*)Number.with(_cTlsSize));
                    c.segBase.add((Object*)Number.with((u32)0));
                    _cTlsSize = _cTlsSize + g.len;
                    continue;
                }
                c.tlsOff.add((Object*)Number.with((u32)$FFFFFFFF));
                _dataEnd = Wasm32.alignUp(_dataEnd, g.align == (u32)0 ? (u32)1 : g.align);
                c.segBase.add((Object*)Number.with(_dataEnd));
                if ((u64)_dataEnd + (u64)g.len > (u64)$FFFFFFFF && (u64)_dataEnd + (u64)g.len > _dataOver)
                    _dataOver = (u64)_dataEnd + (u64)g.len;
                _dataEnd = _dataEnd + g.len;
            }
            // xcc's half reaches C's globals by name (AddrOf of an extern).
            for (u32 i = (u32)0; i < c.o.syms().count(); i = i + (u32)1) {
                WasmObjSym* ds = (WasmObjSym*)c.o.syms().get(i);
                if (ds.kind != (u32)WOBJ_SYM_DATA || !ds.defined() || ds.local()) continue;
                String* nm = c.o.symName(ds);
                if (!cWins(nm, ci)) continue;
                if (_symAddr.get((Hashable*)nm) != (Object*)0) {
                    cObjFail(String.withFormat("'%s' is defined twice, in C and in xc", nm.cString()));
                    continue;
                }
                _symAddr.set((Hashable*)nm, (Object*)Number.with(((Number*)c.segBase.get(ds.seg)).asU32() + ds.off));
            }
        }
        // C's thread-locals (#1235): the TLS template, each TLS segment at its
        // offset in it, then the main thread's own block.
        if (_cTlsSize > (u32)0) {
            _cTlsTemplate = Wasm32.alignUp(_dataEnd, _cTlsAlign);
            _dataEnd = _cTlsTemplate + _cTlsSize;
            _cTlsMain = Wasm32.alignUp(_dataEnd, _cTlsAlign);
            _dataEnd = _cTlsMain + _cTlsSize;
            for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
                Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
                for (u32 i = (u32)0; i < c.o.segs().count(); i = i + (u32)1) {
                    u32 to = ((Number*)c.tlsOff.get(i)).asU32();
                    if (to != (u32)$FFFFFFFF) c.segBase.set(i, (Object*)Number.with(_cTlsTemplate + to));
                }
                for (u32 i = (u32)0; i < c.o.syms().count(); i = i + (u32)1) {
                    WasmObjSym* ts = (WasmObjSym*)c.o.syms().get(i);
                    if (ts.kind != (u32)WOBJ_SYM_DATA || !ts.defined() || ts.local()) continue;
                    if ((ts.flags & (u32)WOBJ_FLAG_TLS) == (u32)0) continue;
                    _cTlsAddr.set((Hashable*)c.o.symName(ts), (Object*)Number.with(((Number*)c.tlsOff.get(ts.seg)).asU32() + ts.off));
                }
            }
        }
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            WasmObjText* tx = new WasmObjText(c.o, (WasmObjResolver*)c);
            for (u32 i = (u32)0; i < c.o.segs().count(); i = i + (u32)1) {
                WasmObjSeg* g = (WasmObjSeg*)c.o.segs().get(i);
                if (g.name != (String*)0 && g.name.hasPrefix(String.withCString(".bss")))
                    continue;
                if (_emitLib) {
                    cObjPlaceLib(c, g, ((Number*)c.segBase.get(i)).asU32());
                    continue;
                }
                String* seg = String.withFormat("  (data (i32.const %lu) %s) ;; %s\n",
                                                ((Number*)c.segBase.get(i)).asU32(), tx.dataText(g).cString(),
                                                g.name == (String*)0 ? "C data" : g.name.cString());
                _dataSegs.add((Object*)seg);
            }
            if (c.err != (String*)0) cObjFail(c.err);
        }
    }

    // A library's C data (#1234): its bytes in the library's one image, each
    // pointer in it zero there and an entry for __wasm_apply_relocs (an
    // address relative to __memory_base, or a slot relative to __table_base).
    void cObjPlaceLib(Wasm32CObj* c, WasmObjSeg* g, u32 base)
    {
        Array* bytes = new Array();
        for (u32 k = (u32)0; k < g.len; k = k + (u32)1)
            bytes.add((Object*)Number.with((u32)c.o.bytes()[g.start + k]));
        for (u32 k = (u32)0; k < c.o.dataRelocs().count(); k = k + (u32)1) {
            WasmObjReloc* rl = (WasmObjReloc*)c.o.dataRelocs().get(k);
            if (rl.at < g.start || rl.at >= g.start + g.len) continue;
            u32 at = rl.at - g.start;
            u32 val = (u32)0;
            u32 isFn = (u32)0;
            if (rl.type == (u32)WOBJ_R_MEMORY_ADDR_I32)
                val = c.dataAddr(c.o, rl.index) + (u32)rl.addend;
            else if (rl.type == (u32)WOBJ_R_TABLE_INDEX_I32) {
                val = c.tableSlot(c.o, rl.index);
                isFn = (u32)1;
            } else
                continue;
            for (u32 q = (u32)0; q < (u32)4; q = q + (u32)1)
                bytes.set(at + q, (Object*)Number.with((u32)0));
            _libRelocAddr.add((Object*)Number.with(base + at));
            _libRelocIsFn.add((Object*)Number.with(isFn));
            _libRelocVal.add((Object*)Number.with(val));
        }
        libPlace(bytes, base);
    }

    // A C function nothing in the module defines is imported from "env".
    void cObjImports()
    {
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            WasmObj* o = c.o;
            WasmObjText* tx = new WasmObjText(o, (WasmObjResolver*)c);
            u32 seen = (u32)0;
            for (u32 i = (u32)0; i < o.imports().count(); i = i + (u32)1) {
                WasmObjImport* im = (WasmObjImport*)o.imports().get(i);
                if (im.kind == (u32)3 && !im.field.equals(String.withCString("__stack_pointer"))
                    && !im.field.equals(String.withCString("__tls_base")) && !im.field.equals(String.withCString("__tls_size"))
                    && !im.field.equals(String.withCString("__tls_align")))
                    cObjFail(String.withFormat("C code imports the global '%s'", im.field.cString()));
                if (im.kind == (u32)1) _cNeedsTable = true;
                if (im.kind != (u32)0) continue;
                String* nm = (String*)c.fnName.get(seen);
                seen = seen + (u32)1;
                if (isDefined(nm) || _importSigs.get((Hashable*)nm) != (Object*)0) continue;
                _importNames.add((Object*)nm);
                if (_cImportNames == (Array*)0) _cImportNames = new Array();
                _cImportNames.add((Object*)nm);
                // Its own module and field (wasi-libc's WASI calls, from
                // wasi_snapshot_preview1, under names of their own).
                if (!im.module.equals(String.withCString("env")))
                    _importPkg.set((Hashable*)nm, (Object*)im.module);
                if (!im.field.equals(nm))
                    _importField.set((Hashable*)nm, (Object*)im.field);
                _importSigs.set((Hashable*)nm, (Object*)tx.signature((WasmObjType*)o.types().get(im.type)).trimmed());
            }
        }
    }

    // The globals C objects define, each named for its object.
    void cObjGlobals(String* out)
    {
        // C's thread-locals (#1235): each instance's own block, and the
        // function that sets a thread's block up from the template (the
        // entry for the main thread, the loader for each thread it starts).
        if (_cTlsSize > (u32)0) {
            out.appendCString("  (global $__tls_base (export \"__tls_base\") (mut i32) (i32.const 0))\n");
            out.appendFormat("  (global $__tls_size (export \"__tls_size\") i32 (i32.const %lu))\n", _cTlsSize);
            out.appendFormat("  (global $__tls_align (export \"__tls_align\") i32 (i32.const %lu))\n", _cTlsAlign);
        }
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            for (u32 i = (u32)0; i < c.o.globals().count(); i = i + (u32)1) {
                WasmObjGlobal* g = (WasmObjGlobal*)c.o.globals().get(i);
                string vt = WasmObjText.valName(g.type);
                if (g.mutable)
                    out.appendFormat("  (global $wobj%u$g%u (mut %s) (%s.const %lld))\n", c.k, i, vt, vt, g.init);
                else
                    out.appendFormat("  (global $wobj%u$g%u %s (%s.const %lld))\n", c.k, i, vt, vt, g.init);
            }
        }
    }

    // A thread's TLS block from the template (#1235).
    void emitTlsInit(String* out)
    {
        if (_cTlsSize == (u32)0) return;
        out.appendFormat("  (func $__wasm_init_tls (export \"__wasm_init_tls\") (param $b i32)\n"
                         "    local.get $b\n    global.set $__tls_base\n"
                         "    local.get $b\n    i32.const %lu\n    i32.const %lu\n    memory.copy\n  )\n",
                         _cTlsTemplate, _cTlsSize);
    }

    // A threaded program with C (#1235): xc's threads start through
    // wasi-libc's pthread_create, so libc sets each one up itself (its
    // stack, TLS block and pthread identity). A thread's record holds the
    // bound method, the pthread_t and a marker the loader knows it by.
    void emitCThreads(String* out)
    {
        if (!_threaded || _cObjs == (Array*)0 || !cDefines(String.withCString("pthread_create"))) return;
        Array* one = new Array();
        one.add((Object*)String.withCString("I32"));
        String* ty = indirectTypeFor(one, (String*)0);
        u32 slot = _fnTableOrder.count() + (u32)1;
        _fnTableIndex.set((Hashable*)String.withCString("__xt_c_trampoline"), (Object*)Number.with(slot));
        _fnTableOrder.add((Object*)String.withCString("__xt_c_trampoline"));
        out.appendFormat(
        "  (func $__xt_c_trampoline (param $a i32) (result i32)\n"
        "    local.get $a\n    i32.load offset=4\n    local.get $a\n    i32.load\n"
        "    call_indirect (type $%s)\n    i32.const 0\n  )\n", ty.cString());
        out.appendFormat(
        "  (func $__xt_c_spawn (export \"__xt_c_spawn\") (param $code i32) (param $recv i32) (result i32)\n"
        "    (local $h i32)\n"
        "    i32.const 16\n    call $malloc\n    local.tee $h\n    i32.eqz\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    local.get $h\n    local.get $code\n    i32.store\n"
        "    local.get $h\n    local.get $recv\n    i32.store offset=4\n"
        "    local.get $h\n    i32.const 1129599058\n    i32.store offset=12\n"
        "    local.get $h\n    i32.const 8\n    i32.add\n    i32.const 0\n    i32.const %lu\n    local.get $h\n"
        "    call $pthread_create\n"
        "    if\n      local.get $h\n      call $free\n      i32.const 0\n      return\n    end\n"
        "    local.get $h\n  )\n", slot);
        // libc's thread entry, which the loader calls in each new thread.
        out.appendCString("  (func $__xt_wasi_thread_start (export \"wasi_thread_start\") (param $t i32) (param $a i32)\n"
                          "    local.get $t\n    local.get $a\n    call $wasi_thread_start\n  )\n");
        out.appendCString(
        "  (func $__xt_c_join (export \"__xt_c_join\") (param $h i32)\n"
        "    local.get $h\n    i32.load offset=8\n    i32.const 0\n    call $pthread_join\n    drop\n"
        "    local.get $h\n    call $free\n  )\n");
        if (cDefines(String.withCString("pthread_detach")))
            out.appendCString(
            "  (func $__xt_c_detach (export \"__xt_c_detach\") (param $h i32)\n"
            "    local.get $h\n    i32.load offset=8\n    call $pthread_detach\n    drop\n  )\n");
    }

    // The main thread's TLS block, set up before main runs.
    void emitMainTls(String* out)
    {
        if (_cTlsSize == (u32)0) return;
        out.appendFormat("    i32.const %lu\n    call $__wasm_init_tls\n", _cTlsMain);
    }

    // The C functions, decoded into the module's text.
    void cObjFunctions(String* out)
    {
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            WasmObj* o = c.o;
            WasmObjText* tx = new WasmObjText(o, (WasmObjResolver*)c);
            tx.setPic(_emitLib);
            for (u32 d = (u32)0; d < o.funcs().count(); d = d + (u32)1) {
                String* nm = (String*)c.fnName.get(o.importFuncs() + d);
                String* f = tx.function(d, String.withFormat("$%s", nm.cString()),
                                        cExported(nm) ? nm.cString() : (string)0);
                if (f == (String*)0) {
                    cObjFail(String.withFormat("C function %s: %s", nm.cString(), tx.why().cString()));
                    return;
                }
                out.append(f);
            }
            for (u32 a = (u32)0; a < c.aliasNames.count(); a = a + (u32)1) {
                u32 fi = ((Number*)c.aliasOf.get(a)).asU32();
                WasmObjType* t = (WasmObjType*)o.types().get(((WasmObjFunc*)o.funcs().get(fi - o.importFuncs())).type);
                String* an = (String*)c.aliasNames.get(a);
                out.appendFormat("  (func $%s", an.cString());
                if (cExported(an)) out.appendFormat(" (export \"%s\")", an.cString());
                for (u32 q = (u32)0; q < t.params.count(); q = q + (u32)1)
                    out.appendFormat(" (param $a%u %s)", q, WasmObjText.valName(((Number*)t.params.get(q)).asU32()));
                for (u32 q = (u32)0; q < t.results.count(); q = q + (u32)1)
                    out.appendFormat(" (result %s)", WasmObjText.valName(((Number*)t.results.get(q)).asU32()));
                out.appendCString("\n");
                for (u32 q = (u32)0; q < t.params.count(); q = q + (u32)1)
                    out.appendFormat("    local.get $a%u\n", q);
                out.appendFormat("    call $%s\n  )\n", ((String*)c.fnName.get(fi)).cString());
            }
            if (c.err != (String*)0) cObjFail(c.err);
        }
    }
    Map*      _definedFns;      // name -> Number@ 1
    Map*      _fnTableIndex;    // name -> Number@ funcref index
    Array*    _fnTableOrder;    // String@
    Array*    _indirectKeys;    // String@ sig text
    Array*    _indirectNames;   // String@ "itN", parallel
    bool      _needsARC;
    bool      _needsAlloc;
    bool      _needsHeapInfo;
    bool      _needsSimd;     // the program asks how far a pointer's heap block runs (Par, #1544)
    bool      _needsFwd;      // the program calls the forward-header runtime (#636)
    bool      _needsCa;       // the program holds the class-array arena (ClassArena.xc, #636)
    Array*    _newSuffixes;     // String@, deduped
    u32       _optLevel;        // 0 = dispatch loop; 1+ = structured CFG
    bool      _tailCalls;       // -x-wasm32,return-call
    // Local-name map (-O1+), the twin of the original's sValueRank: locals
    // are named by the RANK of the value id among the ids in the FINAL body
    // (ascending), because the original's raw ids carry gaps (values its
    // passes allocated and later killed) that no after-the-fact numbering
    // can reproduce. 0 (unset) at -O0 — raw ids, the oracle text.
    u32*      _vRank;
    u32       _vRankN;
    // ── Multi-module modes (W2) — the twins of sEmitLib / sLinkLibs ──────
    bool      _emitLib;         // this module IS a library (relocatable)
    bool      _linkLibs;        // this module is an APP that #imports .wasm libs
    Array*    _libImage;        // emit-lib: Number@ bytes, ONE relative image
    Array*    _libRelocAddr;    // emit-lib: Number@ word offsets
    Array*    _libRelocIsFn;    // emit-lib: Number@ 1=table index, 0=data addr,
                                //   2=another library's data (its __addr_ getter)
    Array*    _libRelocVal;     // emit-lib: Number@ value (index / rel addr),
                                //   or String@ the symbol name for kind 2
    Array*    _getterNames;     // emit-lib: String@ __addr_ getter symbols
    Array*    _getterOffs;      // emit-lib: Number@ their offsets
    Map*      _shSlot;          // emit-lib: shared state's name -> its word (#1696)
    Array*    _shWords;         // emit-lib: Number@ words the loader binds
    Array*    _shNames;         // emit-lib: String@ the state each names
    u32       _shTab;           // emit-lib: their table's offset, 0 for none
    Map*      _externAddrPkg;   // link-libs/emit-lib: extern data sym name -> pkg
    Array*    _externAddrOrder; // link-libs/emit-lib: registration order
    Array*    _fixupAddrs;      // link-libs: Number@ app vtable word addrs
    Array*    _fixupNames;      // link-libs: String@ the extern sym each holds
    bool      _needsWeakReg;    // emit-lib: WeakRegister opcodes present
    bool      _needsWeakUnreg;  // emit-lib: WeakUnregister opcodes present
    bool      _needsItab;       // ProtoDispatch/ProtoLoad present: emit $__xtc_itab
    // A threaded app (the reference's sThreaded, wasm32-threads.md): shared
    // imported memory, passive data, the allocator's words at _rtWords under
    // a re-entrant lock, atomic refcounts. -f[no-]thread-safe-arc forces it
    // (1 / 0); -1 decides by whether the module spawns a thread.
    bool      _threaded;
    bool      _sinitRun;        // the module calls the loader's _xtc_sinit_run
    u32       _vaBufSize;       // __xtc_va_buf's size, once placed (0: none)
    u32       _rtWords;
    i32       _arcOverride;

    void init(void) { _optLevel = (u32)0; _tailCalls = false; _vRank = (u32*)0; _vRankN = (u32)0; _arcOverride = (i32)-1;
                      _stackSize = (u32)1048576; }

    void setThreadSafeArcOverride(i32 mode) { _arcOverride = mode; }

    void setEmitLib(bool on)  { _emitLib = on; }
    void setLinkLibs(bool on) { _linkLibs = on; }
    // --stack-size: the shadow stack's bytes, on 16; 0 = the 1 MiB default.
    void setStackSize(u32 bytes)
    {
        _stackSize = bytes == (u32)0 ? (u32)1048576 : Wasm32.alignUp(bytes, (u32)16);
    }

    u32 vnum(u32 vid)
    {
        if (_vRank == 0) return vid;
        if (vid < _vRankN && _vRank[vid] != (u32)$FFFFFFFF) return _vRank[vid];
        return vid;
    }

    void dropRank(void)
    {
        if (_vRank != 0) delete _vRank;
        _vRank = (u32*)0;
        _vRankN = (u32)0;
    }

    void markSeen(bool* seen, u32 nIds, Array* list)
    {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            markSeenOne(seen, nIds, (IRInsn*)list.get(i));
    }

    void markSeenOne(bool* seen, u32 nIds, IRInsn* n)
    {
        if (n.res() != 0 && n.res().pid() < nIds) seen[n.res().pid()] = true;
        if (n.memRes() != 0 && n.memRes().pid() < nIds) seen[n.memRes().pid()] = true;
        for (u32 i = (u32)0; i < n.ops().count(); i = i + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(i);
            if (o.kind() != (u8)OPK_USE || o.val() == 0) continue;
            if (o.val().pid() < nIds) seen[o.val().pid()] = true;
        }
    }

    // ── Local reuse by live-range colouring (#2164) ──────────────────────
    // One wasm local per SSA value made a function's locals grow with its
    // length. Values of the same wasm type whose live ranges do not overlap
    // now share a local. The analysis has the shape of the arm64 back end's
    // slot colouring:
    //   * backward dataflow liveness with the SSA phi rule: a phi operand is
    //     an edge use at the END of its predecessor (live-out of the
    //     predecessor); a phi result is a def in its block;
    //   * positions are DOUBLED and laid out in reverse postorder (so a
    //     definition precedes its uses): a use sits at 2p, a definition at
    //     2p+1;
    //   * a value's interval starts at its definition and ends at the later
    //     of its last read and the end of every block it is live-out of (a
    //     block-granular over-approximation);
    //   * loop extension, per back edge (target at or before the source in
    //     RPO): a value live at the loop header (live-in of the header, or an
    //     edge read into it) spans the whole loop, as does a value defined
    //     inside the loop and live into a block outside it.
    // Refused a shared local (each keeps a private local): parameters, values
    // holding a frame address (pinned locals and aggregate slots), phi results
    // and their inputs (a phi copy runs at a predecessor's end, outside the phi
    // result's interval), terminators' results, and values with no remaining
    // definition or no interval. The rest are assigned greedily by interval
    // start (ties by value id) to the lowest-numbered local of their wasm
    // type whose previous occupant's interval ended strictly before the new
    // start.
    static bool mHas(Map* m, Object* k)
    {
        return m.get((Hashable*)k) != (Object*)0;
    }

    static void mAdd(Map* m, Object* k)
    {
        m.set((Hashable*)k, k);
    }

    static Map* mCopy(Map* src)
    {
        Map* out = new Map();
        Array* ks = src.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1) {
            Hashable* k = (Hashable*)ks.get(i);
            out.set(k, src.get(k));
        }
        return out;
    }

    static void mUnion(Map* dst, Map* src)
    {
        Array* ks = src.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1) {
            Hashable* k = (Hashable*)ks.get(i);
            dst.set(k, src.get(k));
        }
    }

    static void mMinus(Map* dst, Map* src)
    {
        Array* ks = src.allKeys();
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            dst.remove((Hashable*)ks.get(i));
    }

    static bool mSame(Map* a, Map* b)
    {
        Array* ks = a.allKeys();
        if (ks.count() != b.allKeys().count()) return false;
        for (u32 i = (u32)0; i < ks.count(); i = i + (u32)1)
            if (b.get((Hashable*)ks.get(i)) == (Object*)0) return false;
        return true;
    }

    i32 blockIdxOf(IRFunc* fn, IRBlock* b)
    {
        Array* bs = fn.blocks();
        for (u32 i = (u32)0; i < bs.count(); i = i + (u32)1)
            if ((IRBlock*)bs.get(i) == b) return (i32)i;
        return (i32)-1;
    }

    // Stable merge sort of the value array by interval start; the candidates
    // arrive in ascending value-id order, so equal starts keep that order.
    void sortCandsByStart(Array* a, Map* startMap)
    {
        u32 n = a.count();
        if (n < (u32)2) return;
        i32* key = new i32[n];
        u32* src = new u32[n];
        u32* dst = new u32[n];
        for (u32 i = (u32)0; i < n; i = i + (u32)1) {
            key[i] = ((Number*)startMap.get((Hashable*)a.get(i))).asI32();
            src[i] = i;
        }
        u32 width = (u32)1;
        while (width < n) {
            u32 lo = (u32)0;
            while (lo < n) {
                u32 mid = lo + width < n ? lo + width : n;
                u32 hi = mid + width < n ? mid + width : n;
                u32 x = lo;
                u32 y = mid;
                for (u32 k = lo; k < hi; k = k + (u32)1) {
                    if (x >= mid || (y < hi && key[src[y]] < key[src[x]])) {
                        dst[k] = src[y];
                        y = y + (u32)1;
                    } else {
                        dst[k] = src[x];
                        x = x + (u32)1;
                    }
                }
                lo = hi;
            }
            u32* t = src; src = dst; dst = t;
            width = width + width;
        }
        Array* orig = new Array();
        for (u32 i = (u32)0; i < n; i = i + (u32)1) orig.add(a.get(i));
        for (u32 i = (u32)0; i < n; i = i + (u32)1) a.set(i, orig.get(src[i]));
        delete src;
        delete dst;
        delete key;
    }

    Array* assignLocals(IRFunc* fn, WasmFnCtx* ctx, Array* orderedIds)
    {
        Array* blocks = fn.blocks();
        u32 nb = blocks.count();
        u32 nIds = fn.byId().count();
        u32 m0 = nIds == (u32)0 ? (u32)1 : nIds;
        u32 mb = nb == (u32)0 ? (u32)1 : nb;

        u32 nParams = fn.params().count();
        u32* paramOld = new u32[nParams == (u32)0 ? (u32)1 : nParams];
        for (u32 i = (u32)0; i < nParams; i = i + (u32)1) paramOld[i] = vnum(i);
        if (_vRank == (u32*)0) {
            _vRank = new u32[m0];
            _vRankN = nIds;
        }
        // Every id not mapped below keeps the raw-id fallback, as the
        // original's fresh map does.
        for (u32 i = (u32)0; i < m0; i = i + (u32)1) _vRank[i] = (u32)$FFFFFFFF;
        u32 nextLocal = (u32)0;
        for (u32 i = (u32)0; i < nParams; i = i + (u32)1) {
            if (i < nIds) _vRank[i] = paramOld[i];
            if (paramOld[i] + (u32)1 > nextLocal) nextLocal = paramOld[i] + (u32)1;
        }

        // Values a shared local is refused for.
        Map* defined = new Map();
        Map* noShare = new Map();
        for (u32 bi = 0; bi < nb; bi = bi + (u32)1) {
            IRBlock* bb = (IRBlock*)blocks.get(bi);
            for (u32 p = (u32)0; p < bb.phis().count(); p = p + (u32)1) {
                IRInsn* phi = (IRInsn*)bb.phis().get(p);
                if (phi.res() != 0) {
                    mAdd(defined, (Object*)phi.res());
                    mAdd(noShare, (Object*)phi.res());
                }
                for (u32 k = (u32)0; k < phi.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)phi.ops().get(k);
                    if (o.kind() == (u8)OPK_USE && o.val() != 0)
                        mAdd(noShare, (Object*)o.val());
                }
            }
            for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                IRInsn* n = (IRInsn*)bb.insns().get(i);
                if (n.res() != 0) mAdd(defined, (Object*)n.res());
            }
            if (bb.term() != 0 && bb.term().res() != 0)
                mAdd(noShare, (Object*)bb.term().res());
        }
        for (u32 vid = 0; vid < nIds; vid = vid + (u32)1) {
            if (ctx._pinnedOff[vid] == (u32)$FFFFFFFF && ctx._aggSlot[vid] == (u32)$FFFFFFFF)
                continue;
            IRValue* v = fn.valueWithId(vid);
            if (v != (IRValue*)0) mAdd(noShare, (Object*)v);
        }

        // Successors (terminator block operands, in operand order) and
        // phi-edge reads (phi operand (pred, value) is a use at pred's end).
        Array* succIdx = new Array();
        for (u32 bi = 0; bi < nb; bi = bi + (u32)1) {
            Array* s = new Array();
            IRBlock* bb = (IRBlock*)blocks.get(bi);
            IRInsn* t = bb.term();
            if (t != 0) {
                for (u32 k = (u32)0; k < t.ops().count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)t.ops().get(k);
                    if (o.kind() != (u8)OPK_BLOCK || o.blk() == 0) continue;
                    i32 si = blockIdxOf(fn, o.blk());
                    if (si >= 0) s.add((Object*)Number.with((u32)si));
                }
            }
            succIdx.add((Object*)s);
        }
        Array* phiEdge = new Array();
        for (u32 bi = 0; bi < nb; bi = bi + (u32)1) phiEdge.add((Object*)new Map());
        for (u32 si = 0; si < nb; si = si + (u32)1) {
            IRBlock* bb = (IRBlock*)blocks.get(si);
            for (u32 p = (u32)0; p < bb.phis().count(); p = p + (u32)1) {
                IRInsn* phi = (IRInsn*)bb.phis().get(p);
                for (u32 k = (u32)0; k + (u32)1 < phi.ops().count(); k = k + (u32)2) {
                    IROperand* bo = (IROperand*)phi.ops().get(k);
                    IROperand* vo = (IROperand*)phi.ops().get(k + (u32)1);
                    if (bo.kind() != (u8)OPK_BLOCK || bo.blk() == 0) continue;
                    if (vo.kind() != (u8)OPK_USE || vo.val() == 0) continue;
                    i32 predBi = blockIdxOf(fn, bo.blk());
                    if (predBi >= 0)
                        mAdd((Map*)phiEdge.get((u32)predBi), (Object*)vo.val());
                }
            }
        }

        // Reverse postorder over the CFG (successors in operand order; any
        // block unreachable from the entry is rooted in block order after it).
        u32* rpoOf = new u32[mb];
        u32* rpoBlock = new u32[mb];
        for (u32 i = (u32)0; i < mb; i = i + (u32)1) { rpoOf[i] = (u32)0; rpoBlock[i] = (u32)0; }
        {
            bool* visited = new bool[mb];
            for (u32 i = (u32)0; i < mb; i = i + (u32)1) visited[i] = false;
            u32* post = new u32[mb];
            u32 postN = (u32)0;
            u32* stackB = new u32[mb + (u32)2];
            u32* stackI = new u32[mb + (u32)2];
            for (u32 root = 0; root < nb; root = root + (u32)1) {
                if (visited[root]) continue;
                visited[root] = true;
                u32 sp = (u32)1;
                stackB[0] = root;
                stackI[0] = (u32)0;
                while (sp > (u32)0) {
                    u32 b = stackB[sp - (u32)1];
                    u32 i = stackI[sp - (u32)1];
                    Array* s = (Array*)succIdx.get(b);
                    if (i < s.count()) {
                        stackI[sp - (u32)1] = i + (u32)1;
                        u32 t = ((Number*)s.get(i)).asU32();
                        if (!visited[t]) {
                            visited[t] = true;
                            stackB[sp] = t;
                            stackI[sp] = (u32)0;
                            sp = sp + (u32)1;
                        }
                    } else {
                        post[postN] = b;
                        postN = postN + (u32)1;
                        sp = sp - (u32)1;
                    }
                }
            }
            for (u32 k = (u32)0; k < nb; k = k + (u32)1) {
                u32 b = post[nb - (u32)1 - k];
                rpoOf[b] = k;
                rpoBlock[k] = b;
            }
            delete visited;
            delete post;
            delete stackB;
            delete stackI;
        }

        // Positions, defs and uses.
        Array* defSet = new Array();
        Array* ueUse = new Array();
        Array* phiResAt = new Array();
        i32* blkEnd = new i32[mb];
        i32* blkStart = new i32[mb];
        for (u32 i = (u32)0; i < nb; i = i + (u32)1) {
            defSet.add((Object*)new Map());
            ueUse.add((Object*)new Map());
            phiResAt.add((Object*)new Map());
            blkEnd[i] = 0;
            blkStart[i] = 0;
        }
        Map* defPos = new Map();
        Map* defBlock = new Map();
        Map* lastUse = new Map();
        i32 pos = (i32)0;
        for (u32 rk = (u32)0; rk < nb; rk = rk + (u32)1) {
            u32 bi = rpoBlock[rk];
            IRBlock* b = (IRBlock*)blocks.get(bi);
            blkStart[bi] = pos;
            Map* defs = (Map*)defSet.get(bi);
            Map* ue = (Map*)ueUse.get(bi);
            for (u32 p = (u32)0; p < b.phis().count(); p = p + (u32)1) {
                IRInsn* phi = (IRInsn*)b.phis().get(p);
                if (phi.res() != 0) {
                    defPos.set((Hashable*)phi.res(), (Object*)Number.withI32(pos));
                    defBlock.set((Hashable*)phi.res(), (Object*)Number.with(bi));
                    mAdd(defs, (Object*)phi.res());
                    mAdd((Map*)phiResAt.get(bi), (Object*)phi.res());
                }
                pos = pos + 1;
            }
            for (u32 i = (u32)0; i < b.insns().count(); i = i + (u32)1) {
                IRInsn* insn = (IRInsn*)b.insns().get(i);
                Array* ops = insn.ops();
                for (u32 k = (u32)0; k < ops.count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)ops.get(k);
                    if (o.kind() != (u8)OPK_USE || o.val() == 0) continue;
                    if (!mHas(defs, (Object*)o.val())) mAdd(ue, (Object*)o.val());
                    lastUse.set((Hashable*)o.val(), (Object*)Number.withI32(pos));
                }
                if (insn.res() != 0) {
                    defPos.set((Hashable*)insn.res(), (Object*)Number.withI32(pos));
                    defBlock.set((Hashable*)insn.res(), (Object*)Number.with(bi));
                    mAdd(defs, (Object*)insn.res());
                }
                pos = pos + 1;
            }
            if (b.term() != 0) {
                Array* ops = b.term().ops();
                for (u32 k = (u32)0; k < ops.count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)ops.get(k);
                    if (o.kind() != (u8)OPK_USE || o.val() == 0) continue;
                    if (!mHas(defs, (Object*)o.val())) mAdd(ue, (Object*)o.val());
                    lastUse.set((Hashable*)o.val(), (Object*)Number.withI32(pos));
                }
                pos = pos + 1;
            }
            blkEnd[bi] = pos - 1;
        }

        // Backward dataflow to a fixpoint.
        Array* liveIn = new Array();
        Array* liveOut = new Array();
        for (u32 i = (u32)0; i < nb; i = i + (u32)1) {
            liveIn.add((Object*)new Map());
            liveOut.add((Object*)new Map());
        }
        bool changed = true;
        while (changed) {
            changed = false;
            for (u32 ri = nb; ri > (u32)0; ri = ri - (u32)1) {
                u32 bi = rpoBlock[ri - (u32)1];
                Map* out = mCopy((Map*)phiEdge.get(bi));
                Array* ss = (Array*)succIdx.get(bi);
                for (u32 k = (u32)0; k < ss.count(); k = k + (u32)1) {
                    u32 sn = ((Number*)ss.get(k)).asU32();
                    Map* sin = mCopy((Map*)liveIn.get(sn));
                    mMinus(sin, (Map*)phiResAt.get(sn));
                    mUnion(out, sin);
                }
                Map* inS = mCopy((Map*)ueUse.get(bi));
                Map* od = mCopy(out);
                mMinus(od, (Map*)defSet.get(bi));
                mUnion(inS, od);
                if (!mSame(out, (Map*)liveOut.get(bi)) || !mSame(inS, (Map*)liveIn.get(bi))) {
                    liveOut.set(bi, (Object*)out);
                    liveIn.set(bi, (Object*)inS);
                    changed = true;
                }
            }
        }

        // Interval end = max(last read, end of any block the value is live-out of).
        Map* endByVal = new Map();
        for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
            i32 be = (i32)2 * blkEnd[bi] + (i32)2;
            Array* lks = ((Map*)liveOut.get(bi)).allKeys();
            for (u32 q = (u32)0; q < lks.count(); q = q + (u32)1) {
                Object* v = lks.get(q);
                Number* cur = (Number*)endByVal.get((Hashable*)v);
                if (cur == (Number*)0 || be > cur.asI32())
                    endByVal.set((Hashable*)v, (Object*)Number.withI32(be));
            }
        }
        Map* allVals = new Map();
        Array* dk = defPos.allKeys();
        for (u32 q = (u32)0; q < dk.count(); q = q + (u32)1) mAdd(allVals, dk.get(q));
        Array* lk = lastUse.allKeys();
        for (u32 q = (u32)0; q < lk.count(); q = q + (u32)1) mAdd(allVals, lk.get(q));
        Array* ek = endByVal.allKeys();
        for (u32 q = (u32)0; q < ek.count(); q = q + (u32)1) mAdd(allVals, ek.get(q));
        Map* ivStart = new Map();
        Map* ivEnd = new Map();
        Array* avs = allVals.allKeys();
        for (u32 q = (u32)0; q < avs.count(); q = q + (u32)1) {
            IRValue* v = (IRValue*)avs.get(q);
            i32 st = (i32)0;
            Number* dp = (Number*)defPos.get((Hashable*)v);
            if (dp != (Number*)0) st = (i32)2 * dp.asI32() + (i32)1;
            i32 en = st;
            Number* lu = (Number*)lastUse.get((Hashable*)v);
            if (lu != (Number*)0) {
                i32 le = (i32)2 * lu.asI32();
                if (le > en) en = le;
            }
            Number* ev = (Number*)endByVal.get((Hashable*)v);
            if (ev != (Number*)0) {
                if (ev.asI32() > en) en = ev.asI32();
            }
            ivStart.set((Hashable*)v, (Object*)Number.withI32(st));
            ivEnd.set((Hashable*)v, (Object*)Number.withI32(en));
        }

        // Loop extension per back edge (target at or before the source in
        // RPO; a cross edge to an earlier RPO block is treated the same,
        // which only lengthens intervals).
        if (nb > (u32)0) {
            Array* predIdx = new Array();
            for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) predIdx.add((Object*)new Array());
            for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
                Array* ss = (Array*)succIdx.get(bi);
                for (u32 k = (u32)0; k < ss.count(); k = k + (u32)1) {
                    u32 t = ((Number*)ss.get(k)).asU32();
                    ((Array*)predIdx.get(t)).add((Object*)Number.with(bi));
                }
            }
            for (u32 bi = (u32)0; bi < nb; bi = bi + (u32)1) {
                IRBlock* bb = (IRBlock*)blocks.get(bi);
                IRInsn* t = bb.term();
                if (t == 0) continue;
                Array* tops = t.ops();
                for (u32 k = (u32)0; k < tops.count(); k = k + (u32)1) {
                    IROperand* o = (IROperand*)tops.get(k);
                    if (o.kind() != (u8)OPK_BLOCK || o.blk() == 0) continue;
                    i32 hbi = blockIdxOf(fn, o.blk());
                    if (hbi < 0) continue;
                    u32 hb = (u32)hbi;
                    if (rpoOf[hb] > rpoOf[bi]) continue;
                    bool* inLoop = new bool[mb];
                    for (u32 z = (u32)0; z < mb; z = z + (u32)1) inLoop[z] = false;
                    inLoop[hb] = true;
                    Array* stack = new Array();
                    if (bi != hb) {
                        inLoop[bi] = true;
                        stack.add((Object*)Number.with(bi));
                    }
                    while (stack.count() > (u32)0) {
                        u32 x = ((Number*)stack.get(stack.count() - (u32)1)).asU32();
                        stack.removeLast();
                        Array* ps = (Array*)predIdx.get(x);
                        for (u32 k2 = (u32)0; k2 < ps.count(); k2 = k2 + (u32)1) {
                            u32 p = ((Number*)ps.get(k2)).asU32();
                            if (p == hb || inLoop[p]) continue;
                            inLoop[p] = true;
                            stack.add((Object*)Number.with(p));
                        }
                    }
                    i32 loopLo = (i32)-1;
                    i32 loopHi = (i32)-1;
                    for (u32 z = (u32)0; z < nb; z = z + (u32)1) {
                        if (!inLoop[z]) continue;
                        i32 lo = (i32)2 * blkStart[z];
                        i32 hi = (i32)2 * blkEnd[z] + (i32)2;
                        if (loopLo < (i32)0 || lo < loopLo) loopLo = lo;
                        if (hi > loopHi) loopHi = hi;
                    }
                    Map* liveAt = mCopy((Map*)liveIn.get(hb));
                    mUnion(liveAt, (Map*)liveOut.get(bi));
                    Map* outsideLive = new Map();
                    for (u32 z = (u32)0; z < nb; z = z + (u32)1)
                        if (!inLoop[z]) mUnion(outsideLive, (Map*)liveIn.get(z));
                    Array* vs = ivStart.allKeys();
                    for (u32 q = (u32)0; q < vs.count(); q = q + (u32)1) {
                        IRValue* v = (IRValue*)vs.get(q);
                        i32 st = ((Number*)ivStart.get((Hashable*)v)).asI32();
                        i32 en = ((Number*)ivEnd.get((Hashable*)v)).asI32();
                        if (mHas(liveAt, (Object*)v)) {
                            if (loopLo < st) st = loopLo;
                            if (loopHi > en) en = loopHi;
                        }
                        Number* db = (Number*)defBlock.get((Hashable*)v);
                        if (db != (Number*)0 && inLoop[db.asU32()]
                            && mHas(outsideLive, (Object*)v)) {
                            if (loopHi > en) en = loopHi;
                        }
                        ivStart.set((Hashable*)v, (Object*)Number.withI32(st));
                        ivEnd.set((Hashable*)v, (Object*)Number.withI32(en));
                    }
                    delete inLoop;
                }
            }
        }

        // Assignment: private locals first (ascending id order), then the
        // shareable values greedily by interval start, ties by id.
        Array* declLines = new Array();
        Array* cands = new Array();
        u32 declCount = orderedIds != (Array*)0 ? orderedIds.count() : nIds;
        for (u32 di = (u32)0; di < declCount; di = di + (u32)1) {
            u32 vid = orderedIds != (Array*)0 ? ((Number*)orderedIds.get(di)).asU32() : di;
            if (vid < nParams) continue;                 // params are wasm params
            IRValue* v = fn.valueWithId(vid);
            if (v == (IRValue*)0 || Wasm32.memOrVoid(v.ty())) continue;
            bool holdsAddr = vid < nIds
                          && (ctx._pinnedOff[vid] != (u32)$FFFFFFFF
                           || ctx._aggSlot[vid]  != (u32)$FFFFFFFF);
            bool priv = holdsAddr || !mHas(defined, (Object*)v)
                     || mHas(noShare, (Object*)v)
                     || ivStart.get((Hashable*)v) == (Object*)0
                     || ivEnd.get((Hashable*)v) == (Object*)0;
            if (priv) {
                u32 num = nextLocal;
                nextLocal = nextLocal + (u32)1;
                if (vid < _vRankN) _vRank[vid] = num;
                if (vid < nIds) ctx._declared[vid] = true;
                String* ty = holdsAddr ? String.withCString("i32") : Wasm32.valType(v.ty());
                declLines.add((Object*)String.withFormat("    (local $v%lu %s)\n",
                                                         num, ty.cString()));
            } else {
                cands.add((Object*)v);
            }
        }
        sortCandsByStart(cands, ivStart);
        Map* poolNums = new Map();
        Map* poolEnds = new Map();
        for (u32 ci = (u32)0; ci < cands.count(); ci = ci + (u32)1) {
            IRValue* v = (IRValue*)cands.get(ci);
            String* ty = Wasm32.valType(v.ty());
            i32 st = ((Number*)ivStart.get((Hashable*)v)).asI32();
            i32 en = ((Number*)ivEnd.get((Hashable*)v)).asI32();
            Array* nums = (Array*)poolNums.get((Hashable*)ty);
            if (nums == (Array*)0) {
                nums = new Array();
                poolNums.set((Hashable*)ty, (Object*)nums);
                poolEnds.set((Hashable*)ty, (Object*)new Array());
            }
            Array* ends = (Array*)poolEnds.get((Hashable*)ty);
            i32 pick = (i32)-1;
            for (u32 i = (u32)0; i < nums.count(); i = i + (u32)1) {
                if (((Number*)ends.get(i)).asI32() < st) {
                    pick = (i32)((Number*)nums.get(i)).asU32();
                    ends.set(i, (Object*)Number.withI32(en));
                    break;
                }
            }
            if (pick < 0) {
                pick = (i32)nextLocal;
                nextLocal = nextLocal + (u32)1;
                nums.add((Object*)Number.with((u32)pick));
                ends.add((Object*)Number.withI32(en));
                declLines.add((Object*)String.withFormat("    (local $v%lu %s)\n",
                                                         (u32)pick, ty.cString()));
            }
            if (v.pid() < _vRankN) _vRank[v.pid()] = (u32)pick;
            if (v.pid() < nIds) ctx._declared[v.pid()] = true;
        }
        return declLines;
    }

    // Mirrors +[XTWasmBackend setOptLevel:]: at -O1+ every reducible
    // function is emitted as real nested block/loop/if; -O0 keeps the
    // br_table dispatch loop byte for byte.
    void setOptLevel(u32 level) { _optLevel = level; }
    void setTailCalls(bool on)  { _tailCalls = on; }

    // The key arrays in ascending numeric order, a stable sorted copy (#540;
    // it was an insertion sort). Matches the original's sorted walk of
    // pinnedOffset / aggSlot keys.
    static Array* ascendingKeys(Array* keys)
    {
        Array* out = SortStable.copy(keys);
        SortStable.byU32(out, out);
        return out;
    }

    // ── Widths (the type-width invariant's backend side) ─────────────────
    static bool isPtrTy(String* t)
    { return IRType.isPtr(t); }

    static bool isAggTy(String* t)
    { return IRType.isAgg(t); }

    static bool isVecTy(String* t)
    { return IRType.isVec(t); }

    // The lane type a Vec(lane) carries — brace-matched, as pointeeOf does.
    static String* laneOf(String* t)
    {
        if (!Wasm32.isVecTy(t)) return (String*)0;
        u32 depth = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1) {
            u8 c = t.byteAt(i);
            if (c == (u8)'(') depth = depth + (u32)1;
            else if (c == (u8)')') {
                if (depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4);
                depth = depth - (u32)1;
            }
            else if (c == (u8)',' && depth == (u32)0)
                return t.substringBytes((u32)4, i - (u32)4);
        }
        return (String*)0;
    }

    // The wasm SIMD shape prefix for a vector's lane type ("i32x4" etc.);
    // 0 for a lane wasm has no 128-bit shape for (never produced by the
    // vectoriser).
    static String* laneShape(String* lane)
    {
        if (lane == (String*)0) return (String*)0;
        if (IRType.is(lane, tyI8) || IRType.is(lane, tyU8))
            return String.withCString("i8x16");
        if (IRType.is(lane, tyI16) || IRType.is(lane, tyU16))
            return String.withCString("i16x8");
        if (IRType.is(lane, tyI32) || IRType.is(lane, tyU32))
            return String.withCString("i32x4");
        if (IRType.is(lane, tyF32)) return String.withCString("f32x4");
        return (String*)0;
    }

    static bool memOrVoid(String* t)
    {
        return t == (String*)0 || IRType.is(t, tyMem)
            || IRType.is(t, tyVoid);
    }

    static bool is64Ty(String* t)
    {
        return t != (String*)0 && (IRType.is(t, tyI64)
                                || IRType.is(t, tyU64));
    }

    static bool isSignedTy(String* t)
    {
        return t != (String*)0 && (IRType.is(t, tyI8)
                                || IRType.is(t, tyI16)
                                || IRType.is(t, tyI32)
                                || IRType.is(t, tyI64));
    }

    // XTIRType.byteWidth: fixed-width leaves only; 0 for Ptr/Agg/Void/Mem.
    static u32 leafWidth(String* t)
    {
        return IRType.bytes(t);
    }

    // wasmFieldWidth: pointers are 4 here, aggregates their full size.
    u32 fieldWidth(String* t)
    {
        if (t == (String*)0) return (u32)0;
        if (Wasm32.isPtrTy(t)) return (u32)4;
        if (Wasm32.isAggTy(t)) return aggSize(layoutOf(t));
        return Wasm32.leafWidth(t);
    }

    u32 aggSize(IRLayout* lay)
    {
        if (lay == (IRLayout*)0) return (u32)0;
        u32 total = lay.size();
        if (lay.isArray()) {
            u32 a = lay.elemCount() * fieldWidth(lay.elemType());
            return a > total ? a : total;
        }
        for (u32 i = (u32)0; i < lay.fieldCount(); i = i + (u32)1) {
            u32 end = lay.offsetAt(i) + fieldWidth(lay.typeAt(i));
            if (end > total) total = end;
        }
        return total;
    }

    // The RECORDED offset (blewit #5): never re-derived.
    u32 fieldOffset(IRLayout* lay, u32 idx)
    {
        if (lay == (IRLayout*)0 || idx >= lay.fieldCount()) return aggSize(lay);
        return lay.offsetAt(idx);
    }

    // A value's wasm VALUE type; aggregates are their slot ADDRESS (i32).
    static String* valType(String* t)
    {
        if (t == (String*)0) return String.withCString("i32");
        if (IRType.is(t, tyI64) || IRType.is(t, tyU64))
            return String.withCString("i64");
        if (IRType.is(t, tyF32)) return String.withCString("f32");
        if (IRType.is(t, tyF64)) return String.withCString("f64");
        if (IRType.isVec(t)) return String.withCString("v128");
        return String.withCString("i32");
    }

    // Canonicalisation (spec §3.1: u8+u8 wraps).
    static String* canonSuffix(String* t)
    {
        if (t == (String*)0) return (String*)0;
        if (IRType.is(t, tyI8))
            return String.withCString("    i32.extend8_s\n");
        if (IRType.is(t, tyI16))
            return String.withCString("    i32.extend16_s\n");
        if (IRType.is(t, tyU8))
            return String.withCString("    i32.const 255\n    i32.and\n");
        if (IRType.is(t, tyU16))
            return String.withCString("    i32.const 65535\n    i32.and\n");
        if (IRType.is(t, tyBool))
            return String.withCString("    i32.const 1\n    i32.and\n");
        return (String*)0;
    }

    // The pointee of `Ptr(T, window)` — first depth-0 comma ends it.
    static String* pointeeOf(String* t)
    {
        if (!Wasm32.isPtrTy(t)) return (String*)0;
        u32 depth = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1) {
            u8 c = t.byteAt(i);
            if (c == (u8)'(') depth = depth + (u32)1;
            else if (c == (u8)')') {
                if (depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4);
                depth = depth - (u32)1;
            }
            else if (c == (u8)',' && depth == (u32)0) return t.substringBytes((u32)4, i - (u32)4);
        }
        return (String*)0;
    }

    // The layout an `Agg(N)` names, or null.
    IRLayout* layoutOf(String* t)
    {
        if (!Wasm32.isAggTy(t)) return (IRLayout*)0;
        u32 n = (u32)0;
        for (u32 i = (u32)4; i < t.byteLength(); i = i + (u32)1) {
            u8 c = t.byteAt(i);
            if (c == (u8)')') break;
            if (c < (u8)'0' || c > (u8)'9') return (IRLayout*)0;
            n = n * (u32)10 + (u32)(c - (u8)'0');
        }
        if (_m == (IRModule*)0 || n >= _m.layouts().count()) return (IRLayout*)0;
        return (IRLayout*)_m.layouts().get(n);
    }

    // An operand's type spelling: a use reads its value's, an immediate its own.
    static String* tyOfOp(IROperand* op)
    {
        if (op.kind() == (u8)OPK_USE)
            return op.val() == 0 ? (String*)0 : op.val().ty();
        return op.ty();
    }

    static u32 alignUp(u32 v, u32 a) { return (v + a - (u32)1) & ~(a - (u32)1); }

    IRSymbol* symbolNamed(String* n)
    {
        if (n == (String*)0) return (IRSymbol*)0;
        return (IRSymbol*)_symByName.get((Hashable*)n);
    }

    // ── Small formatting helpers ─────────────────────────────────────────

    // Escape bytes into a WAT data-segment string literal (\xx lowercase).
    static String* watStringLit(Array* bytes)
    {
        String* s = String.withCString("");
        string digits = "0123456789abcdef";
        for (u32 i = (u32)0; i < bytes.count(); i = i + (u32)1) {
            u32 c = ((Number*)bytes.get(i)).asU32() & (u32)$FF;
            if (c >= (u32)$20 && c < (u32)$7F && c != (u32)34 && c != (u32)92)
                s.appendByte((u8)c);
            else {
                s.appendByte((u8)92);
                s.appendByte(digits[(c >> 4) & (u32)$F]);
                s.appendByte(digits[c & (u32)$F]);
            }
        }
        return s;
    }

    // printf's %a for the double the 64 bits spell — macOS normalises
    // subnormals (leading digit 1, exponent below -1022), strips trailing
    // zero nibbles, and always signs the exponent.
    static String* hexFloat(u64 bits)
    {
        String* s = String.withCString("");
        if ((bits >> 63) != (u64)0) s.appendCString("-");
        u32 ef = (u32)((bits >> 52) & (u64)$7FF);
        u64 mant = bits & (u64)$FFFFFFFFFFFFF;
        if (ef == (u32)$7FF) {
            s.appendCString(mant == (u64)0 ? "inf" : "nan");
            return s;
        }
        if (ef == (u32)0 && mant == (u64)0) {
            s.appendCString("0x0p+0");
            return s;
        }
        i32 e;
        u64 frac;
        if (ef == (u32)0) {
            // Subnormal: normalise. value = mant * 2^-1074 = 1.frac * 2^(nb-1074).
            u32 nb = (u32)51;
            while (((mant >> nb) & (u64)1) == (u64)0) nb = nb - (u32)1;
            e = (i32)nb - (i32)1074;
            frac = (mant << ((u64)52 - (u64)nb)) & (u64)$FFFFFFFFFFFFF;
        } else {
            e = (i32)ef - (i32)1023;
            frac = mant;
        }
        s.appendCString("0x1");
        if (frac != (u64)0) {
            string digits = "0123456789abcdef";
            // 13 nibbles, high first, trailing zeros stripped.
            u32 last = (u32)0;
            for (u32 i = (u32)0; i < (u32)13; i = i + (u32)1)
                if (((frac >> ((u64)48 - (u64)4 * (u64)i)) & (u64)$F) != (u64)0) last = i;
            s.appendCString(".");
            for (u32 i = (u32)0; i <= last; i = i + (u32)1)
                s.appendByte(digits[(u32)((frac >> ((u64)48 - (u64)4 * (u64)i)) & (u64)$F)]);
        }
        s.appendCString("p");
        if (e >= (i32)0) s.appendCString("+");
        s.appendFormat("%ld", e);
        return s;
    }

    // (float) of the double the 64 bits spell, as float bits — round to
    // nearest, ties to even; overflow to inf, tiny to signed zero.
    static u32 dblToFltBits(u64 d)
    {
        u32 sign = (u32)(d >> 63) << 31;
        u32 ef = (u32)((d >> 52) & (u64)$7FF);
        u64 m = d & (u64)$FFFFFFFFFFFFF;
        if (ef == (u32)$7FF) {
            if (m == (u64)0) return sign | (u32)$7F800000;
            u32 fm = (u32)(m >> 29) & (u32)$3FFFFF;
            return sign | (u32)$7FC00000 | fm;
        }
        if (ef == (u32)0) return sign;      // double subnormal is far below float range
        i32 ue = (i32)ef - (i32)1023;
        if (ue >= (i32)128) return sign | (u32)$7F800000;
        if (ue >= (i32)-126) {
            u64 keep = m >> 29;
            u64 rest = m & (u64)$1FFFFFFF;
            u64 half = (u64)$10000000;
            if (rest > half || (rest == half && (keep & (u64)1) != (u64)0))
                keep = keep + (u64)1;
            if (keep == (u64)$800000) { keep = (u64)0; ue = ue + (i32)1; }
            if (ue >= (i32)128) return sign | (u32)$7F800000;
            return sign | ((u32)(ue + (i32)127) << 23) | (u32)keep;
        }
        // Float subnormal (or zero): significand with hidden bit, shifted.
        u64 sig = ((u64)1 << 52) | m;
        u32 sh = (u32)29 + (u32)((i32)-126 - ue);
        if (sh > (u32)63) return sign;
        u64 keep2 = sig >> sh;
        u64 rest2 = sig & (((u64)1 << sh) - (u64)1);
        u64 half2 = (u64)1 << (sh - (u32)1);
        if (rest2 > half2 || (rest2 == half2 && (keep2 & (u64)1) != (u64)0))
            keep2 = keep2 + (u64)1;
        return sign | (u32)keep2;
    }

    // The double the float bits spell, as double bits (exact).
    // IEEE-754 bits of an integer, as `(double)v` / `(float)v` would give —
    // round to nearest, ties to even, for magnitudes past the mantissa. Used
    // for an integer immediate that carries a float type (bug 131).
    static u64 dblBitsOfInt(i64 v)
    {
        if (v == (i64)0) return (u64)0;
        u64 sign = (u64)0;
        u64 mag;
        if (v < (i64)0) { sign = (u64)1 << (u64)63; mag = (u64)0 - (u64)v; } else { mag = (u64)v; }
        u32 msb = (u32)0;
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) if (((mag >> (u64)i) & (u64)1) != (u64)0) msb = i;
        u64 mant;
        if (msb <= (u32)52) {
            mant = (mag << (u64)((u32)52 - msb)) & (((u64)1 << (u64)52) - (u64)1);
        } else {
            u32 drop = msb - (u32)52;
            u64 kept = mag >> (u64)drop;
            u64 rem  = mag & (((u64)1 << (u64)drop) - (u64)1);
            u64 half = (u64)1 << (u64)(drop - (u32)1);
            if (rem > half || (rem == half && (kept & (u64)1) != (u64)0)) kept = kept + (u64)1;
            if ((kept >> (u64)53) != (u64)0) { kept = kept >> (u64)1; msb = msb + (u32)1; }
            mant = kept & (((u64)1 << (u64)52) - (u64)1);
        }
        return sign | ((u64)(msb + (u32)1023) << (u64)52) | mant;
    }

    static u32 fltBitsOfInt(i64 v)
    {
        if (v == (i64)0) return (u32)0;
        u32 sign = (u32)0;
        u64 mag;
        if (v < (i64)0) { sign = (u32)1 << (u32)31; mag = (u64)0 - (u64)v; } else { mag = (u64)v; }
        u32 msb = (u32)0;
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) if (((mag >> (u64)i) & (u64)1) != (u64)0) msb = i;
        u32 mant;
        if (msb <= (u32)23) {
            mant = (u32)(mag << (u64)((u32)23 - msb)) & (((u32)1 << (u32)23) - (u32)1);
        } else {
            u32 drop = msb - (u32)23;
            u64 kept = mag >> (u64)drop;
            u64 rem  = mag & (((u64)1 << (u64)drop) - (u64)1);
            u64 half = (u64)1 << (u64)(drop - (u32)1);
            if (rem > half || (rem == half && (kept & (u64)1) != (u64)0)) kept = kept + (u64)1;
            if ((kept >> (u64)24) != (u64)0) { kept = kept >> (u64)1; msb = msb + (u32)1; }
            mant = (u32)kept & (((u32)1 << (u32)23) - (u32)1);
        }
        return sign | ((msb + (u32)127) << (u32)23) | mant;
    }

    static u64 fltToDblBits(u32 f)
    {
        u64 sign = (u64)(f >> 31) << 63;
        u32 ef = (f >> 23) & (u32)$FF;
        u32 fm = f & (u32)$7FFFFF;
        if (ef == (u32)$FF)
            return sign | ((u64)$7FF << 52) | ((u64)fm << 29);
        if (ef == (u32)0) {
            if (fm == (u32)0) return sign;
            // Normalise the subnormal: value = fm * 2^-149.
            u32 nb = (u32)22;
            while (((fm >> nb) & (u32)1) == (u32)0) nb = nb - (u32)1;
            i32 e = (i32)nb - (i32)149 + (i32)1023;
            u64 mm = (((u64)fm << ((u64)52 - (u64)nb)) & (u64)$FFFFFFFFFFFFF);
            return sign | ((u64)e << 52) | mm;
        }
        i32 de = (i32)ef - (i32)127 + (i32)1023;
        return sign | ((u64)de << 52) | ((u64)fm << 29);
    }

    // 16 hex digits -> the u64 they spell.
    static u64 bitsOfHex(String* h)
    {
        u64 v = (u64)0;
        if (h == (String*)0) return v;
        for (u32 i = (u32)0; i < h.byteLength(); i = i + (u32)1) {
            u8 c = h.byteAt(i);
            u32 d = (u32)0;
            if (c >= (u8)'0' && c <= (u8)'9') d = (u32)(c - (u8)'0');
            else if (c >= (u8)'a' && c <= (u8)'f') d = (u32)(c - (u8)'a') + (u32)10;
            else if (c >= (u8)'A' && c <= (u8)'F') d = (u32)(c - (u8)'A') + (u32)10;
            else continue;
            v = (v << 4) | (u64)d;
        }
        return v;
    }

    // A sorted copy in byte order (String.compare),
    // stable and n log n (#540; it was an insertion sort).
    static Array* sorted(Array* names)
    {
        Array* out = SortStable.copy(names);
        SortStable.byString(out);
        return out;
    }

    // The instruction's operands minus the memory token.
    static Array* dataOps(IRInsn* n)
    {
        Array* r = new Array();
        for (u32 i = (u32)0; i < n.ops().count(); i = i + (u32)1) {
            IROperand* o = (IROperand*)n.ops().get(i);
            if (o.kind() == (u8)OPK_USE && o.val() != 0
                && o.val().ty() != (String*)0
                && IRType.is(o.val().ty(), tyMem)) continue;
            r.add((Object*)o);
        }
        return r;
    }

    // ── Module emission ──────────────────────────────────────────────────
    String* assembly(IRModule* mod)
    {
        _m = mod;
        _symByName = new Map();
        _symAddr = new Map();
        _constAddr = new Array();
        _dataSegs = new Array();
        _importSigs = new Map();
        _importNames = new Array();
        _importPkg = new Map();
        _importField = new Map();
        _cNeedsTable = false;
        _fatalImport = false;
        _definedFns = new Map();
        _fnTableIndex = new Map();
        _fnTableOrder = new Array();
        _indirectKeys = new Array();
        _indirectNames = new Array();
        _newSuffixes = new Array();
        _needsARC = false;
        _needsAlloc = false;
        _needsHeapInfo = false;
        _needsSimd = false;
        _needsFwd = false;
        _needsCa = false;
        _libImage = new Array();
        _libRelocAddr = new Array();
        _libRelocIsFn = new Array();
        _libRelocVal = new Array();
        _getterNames = new Array();
        _getterOffs = new Array();
        _shSlot = new Map();
        _shWords = new Array();
        _shNames = new Array();
        _shTab = (u32)0;
        _externAddrPkg = new Map();
        _externAddrOrder = new Array();
        _fixupAddrs = new Array();
        _fixupNames = new Array();
        // Data starts ABOVE 0x10000 (the RTTI `< 0x10000` class-id guard),
        // after the shadow stack there; a LIBRARY's offsets are relative to
        // __memory_base, so start at 0.
        _dataEnd = _emitLib ? (u32)0 : (u32)$10000 + _stackSize;
        _dataOver = (u64)0;

        for (u32 i = (u32)0; i < mod.syms().count(); i = i + (u32)1) {
            IRSymbol* s = (IRSymbol*)mod.syms().get(i);
            if (_symByName.get((Hashable*)s.name()) == (Object*)0)
                _symByName.set((Hashable*)s.name(), (Object*)s);
        }

        for (u32 f = (u32)0; f < mod.funcs().count(); f = f + (u32)1)
            defineFn(((IRFunc*)mod.funcs().get(f)).name());

        // Runtime prescan + the funcref table (app: index 0 reserved;
        // library: indices are relative to __table_base, 0-based).
        for (u32 f = (u32)0; f < mod.funcs().count(); f = f + (u32)1) {
            IRFunc* fn = (IRFunc*)mod.funcs().get(f);
            _fnTableIndex.set((Hashable*)fn.name(),
                              (Object*)Number.with(_fnTableOrder.count()
                                  + (_emitLib ? (u32)0 : (u32)1)));
            _fnTableOrder.add((Object*)fn.name());
        }
        cObjNames();
        cObjAdapters();
        prescanRuntime(mod);
        placeData(mod);
        cObjPlaceData();
        // Atomic counts only for a module that starts threads: unlike arm9 and
        // x86-64, a wasm library (no main) needs none, as threads do not
        // combine with wasm libraries (refused below), so no threaded host
        // can share its objects (#303).
        bool safeArc = _arcOverride >= (i32)0 ? _arcOverride != (i32)0 : CgCommon.spawnsThreads(mod);
        _threaded = safeArc && !_emitLib && !_linkLibs;
        // Thread-safe static initialisers (a program that imports Thread.xc
        // without starting a thread): the loader's _xtc_sinit_run calls each
        // class's initialiser through the table.
        _sinitRun = CgCommon.referencesSymbol(mod, String.withCString("_xtc_sinit_run"));
        // A module that starts threads and is, or links, a library would
        // spawn into nothing (each thread is an instance of one module); as
        // the reference, refused.
        if ((_emitLib || _linkLibs) && CgCommon.spawnsThreads(mod)) {
            Stdio.printf("xcc-cg-wasm32: error: this module starts threads and %s; on wasm32 threads do not "
                         "combine with wasm libraries yet (each thread is an instance of one module on shared memory, "
                         "and a library is a module of its own). Build it as one program.\n",
                         _emitLib ? "is a library" : "links wasm libraries");
            _fatalImport = true;
        }
        // wasm32 memory is at most 4 GB (65536 pages), and a program that
        // starts threads declares a shared memory of at most 1 GB. The data
        // (above the stack) leaves room for the runtime's words and a heap.
        // Past 4 GB its end wrapped, and the data overlapped itself (#1739).
        {
        u64 dend = _dataOver != (u64)0 ? _dataOver : (u64)_dataEnd;
        if (dend > (_threaded ? (u64)$3C000000 : (u64)$F0000000)) {
            Stdio.printf("xcc-cg-wasm32: error: the program's global data ends at %llu bytes; wasm32 memory is 4 GB "
                         "(1 GB for a program that starts threads), so the data must stay under %s\n",
                         dend, _threaded ? "960 MB" : "3.75 GB");
            _fatalImport = true;
        }
        }
        _rtWords = Wasm32.alignUp(_dataEnd, (u32)16);
        _heapBase = Wasm32.alignUp(_threaded ? _rtWords + (u32)32 : _dataEnd, (u32)$10000);
        collectImports(mod);
        cObjImports();

        // Function bodies first: they discover the call_indirect signatures.
        String* fnsOut = String.withCString("");
        for (u32 f = (u32)0; f < mod.funcs().count(); f = f + (u32)1)
            emitFunction((IRFunc*)mod.funcs().get(f), fnsOut);
        if (_cSynth != (Map*)0) {
            _cSynth.set((Hashable*)String.withCString("__heap_base"), (Object*)Number.with(_heapBase));
            _cSynth.set((Hashable*)String.withCString("__data_end"), (Object*)Number.with(_dataEnd));
        }
        cObjFunctions(fnsOut);
        emitTlsInit(fnsOut);
        emitCThreads(fnsOut);
        if (hasCSide()) emitCHeap(fnsOut);
        for (u32 i = (u32)0; _cAdapterOut != (Array*)0 && i < _cAdapterOut.count(); i = i + (u32)1)
            fnsOut.append((String*)_cAdapterOut.get(i));
        if (_needsItab) emitItabHelper(fnsOut);
        if (_emitLib) emitLibStubs(fnsOut);
        else if (_needsAlloc) emitRuntime(fnsOut);
        if (_threaded && _needsAlloc)
            fnsOut = threadedRuntime(fnsOut);
        if (_emitLib) emitLibTail(fnsOut, mod);
        if (_linkLibs && _fixupAddrs.count() > (u32)0) emitAppFixup(fnsOut);

        String* out = String.withCString("");
        if (_emitLib) {
            out.appendFormat(";; module %s — generated by xcc-cg-wasm32 --emit-lib\n",
                             _m.name() == 0 ? "?" : _m.name().cString());
            out.appendFormat(";; xtc-lib data=%lu table=%lu\n",
                             _dataEnd, _fnTableOrder.count());
            out.appendCString("(module\n");
            emitLibHeader(out);
            out.append(fnsOut);
            out.appendCString(")\n");
            return out;
        }
        out.appendFormat(";; module %s — generated by xcc-cg-wasm32\n",
                         _m.name() == 0 ? "?" : _m.name().cString());
        out.appendCString("(module\n");
        if (_threaded)
            out.appendFormat("  (import \"env\" \"memory\" (memory %lu %lu shared))\n",
                             _heapBase / (u32)$10000 + (u32)16, (u32)16384);
        emitHeader(out);
        cObjGlobals(out);
        if (_threaded) {
            // Passive data, copied in once by the first instance.
            String* initFn = String.withCString("  (func $__xt_init_memory (export \"__xt_init_memory\")\n");
            for (u32 i = (u32)0; i < _dataSegs.count(); i = i + (u32)1) {
                String* seg = (String*)_dataSegs.get(i);
                u32 addr = (u32)0;
                u32 len = (u32)0;
                out.append(passiveSegment(seg, &addr, &len));
                initFn.appendFormat("    i32.const %lu\n    i32.const 0\n    i32.const %lu\n"
                                    "    memory.init %lu\n    data.drop %lu\n", addr, len, i, i);
            }
            if (_needsAlloc)
                initFn.appendFormat("    i32.const %lu\n    i32.const %lu\n    i32.atomic.store\n", _rtWords, _heapBase);
            initFn.appendCString("  )\n");
            out.append(initFn);
        } else
            for (u32 i = (u32)0; i < _dataSegs.count(); i = i + (u32)1)
                out.append((String*)_dataSegs.get(i));
        out.append(fnsOut);
        emitMainExport(mod, out);
        out.appendCString(")\n");
        return out;
    }

    // ── emit-lib module header (relocatable, dylink-shaped) ──────────────
    void emitLibHeader(String* out)
    {
        // The C functions this library's C code calls and the app supplies
        // (its sidecar's cImports, #1234).
        if (_cImportNames != (Array*)0 && _cImportNames.count() > (u32)0) {
            out.appendCString("  ;; xtc-lib-cimports");
            Array* ci = Wasm32.sorted(_cImportNames);
            for (u32 i = (u32)0; i < ci.count(); i = i + (u32)1)
                out.appendFormat(" %s", ((String*)ci.get(i)).cString());
            out.appendCString("\n");
        }
        out.appendCString("  (import \"env\" \"memory\" (memory 0))\n");
        out.appendCString(
            "  (import \"env\" \"__indirect_function_table\" (table 0 funcref))\n");
        out.appendCString("  (import \"env\" \"__memory_base\" (global $__memory_base i32))\n");
        out.appendCString("  (import \"env\" \"__table_base\" (global $__table_base i32))\n");
        out.appendCString("  (import \"env\" \"__sp\" (global $__sp (mut i32)))\n");
        out.appendCString("  (import \"env\" \"__stack_low\" (global $__stack_low (mut i32)))\n");
        Array* impNames = Wasm32.sorted(_importNames);
        for (u32 i = (u32)0; i < impNames.count(); i = i + (u32)1) {
            String* name = (String*)impNames.get(i);
            String* pkg = (String*)_importPkg.get((Hashable*)name);
            String* field = (String*)_importField.get((Hashable*)name);
            out.appendFormat("  (import \"%s\" \"%s\" (func $%s %s))\n",
                             pkg == 0 ? "env" : pkg.cString(), (field == 0 ? name : field).cString(),
                             name.cString(),
                             ((String*)_importSigs.get((Hashable*)name)).cString());
        }
        if (_fnTableOrder.count() > (u32)0) {
            out.appendCString("  (elem (global.get $__table_base)");
            for (u32 i = (u32)0; i < _fnTableOrder.count(); i = i + (u32)1)
                out.appendFormat(" $%s", ((String*)_fnTableOrder.get(i)).cString());
            out.appendCString(")\n");
        }
        Array* sigKeys = Wasm32.sorted(_indirectKeys);
        for (u32 i = (u32)0; i < sigKeys.count(); i = i + (u32)1) {
            String* sig = (String*)sigKeys.get(i);
            out.appendFormat("  (type $%s (func %s))\n",
                             indirectNameFor(sig).cString(), sig.cString());
        }
        // The ONE data segment: every symbol at its relative offset inside
        // the payload, placed at __memory_base. Reloc words ride as zero.
        if (_libImage.count() > (u32)0) {
            while (_libImage.count() < _dataEnd)
                _libImage.add((Object*)Number.with((u32)0));
            while (_libImage.count() > _dataEnd)
                _libImage.removeAt(_libImage.count() - (u32)1);
            out.appendFormat("  (data (global.get $__memory_base) \"%s\")\n",
                             Wasm32.watStringLit(_libImage).cString());
        }
    }

    // emit-lib: write bytes into the single relative image at `at`.
    // v as four little-endian bytes, appended to b.
    static void putU32(Array* b, u32 v)
    {
        for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
            b.add((Object*)Number.with((v >> (k * (u32)8)) & (u32)$FF));
    }

    void libPlace(Array* bytes, u32 at)
    {
        while (_libImage.count() < at + bytes.count())
            _libImage.add((Object*)Number.with((u32)0));
        for (u32 i = (u32)0; i < bytes.count(); i = i + (u32)1)
            _libImage.set(at + i, bytes.get(i));
    }

    void prescanRuntime(IRModule* mod)
    {
        bool needsCount = false;
        bool needsDslot = false;   // _xtc_dealloc_get / _set (#1605)
        for (u32 i = (u32)0; i < mod.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)mod.syms().get(i);
            // The dealloc slot's pair (#1605) is called as a declared function
            // (Memory.xc), not a runtime helper the lowering names. As the
            // reference.
            if (sym.name().equals(String.withCString("_xtc_dealloc_get")) || sym.name().equals(String.withCString("_xtc_dealloc_set"))
                || sym.name().equals(String.withCString("_xtc_alloc_usable"))) {
                _needsAlloc = true;
                needsDslot = true;
                continue;
            }
            if (sym.kind() != (u8)SYM_RUNTIME) continue;
            if (sym.name().equals(String.withCString("_xtc_alloc"))) _needsAlloc = true;
            // An owner's set-up writes forward headers with plain stores
            // (#636): retain and release walk them, and the walk is defined.
            else if (sym.name().equals(String.withCString("_xtc_fwd_headers"))) {
                _needsFwd = true;
                _needsAlloc = true;
            }
            else if (sym.name().equals(String.withCString("_xtc_count"))) {
                _needsAlloc = true;
                needsCount = true;
            }
            else if (sym.name().hasPrefix(String.withCString("_xtc_new_"))) {
                _needsAlloc = true;
                addSuffix(sym.name().substringBytes((u32)9, sym.name().byteLength() - (u32)9));
            }
        }
        for (u32 i = (u32)0; i < mod.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)mod.syms().get(i);
            if (sym.kind() != (u8)SYM_FUNCTION) continue;
            if (sym.name().equals(String.withCString("_xtc_heap_free_bytes"))
             || sym.name().equals(String.withCString("_xtc_heap_total_bytes"))
             || sym.name().equals(String.withCString("_xtc_heap_largest"))) {
                _needsHeapInfo = true;
                _needsAlloc = true;
            }
            // par sizes a captured pointer from the heap block it points
            // into (Par.spanOf): the allocator keeps a registry of its large
            // blocks, as the native runtimes do (#1544).
            if (sym.name().equals(String.withCString("_xtc_simd_span"))) {
                _needsSimd = true;
                _needsAlloc = true;
            }
            if (sym.name().equals(String.withCString("_xtc_fwd_init")) || sym.name().equals(String.withCString("_xtc_fwd_init_n"))
             || sym.name().equals(String.withCString("_xtc_retain_fwd")) || sym.name().equals(String.withCString("_xtc_release_fwd"))) {
                _needsFwd = true;
                _needsAlloc = true;
            }
        }
        if (needsCount) addSuffix(String.withCString("__count__"));
        if (needsDslot) addSuffix(String.withCString("__dslot__"));
        // The class-array arena (#636), where the program kept it (a program
        // with no array of instances lets it go): retain, release and weak
        // references of an element go to its array, and dealloc frees an
        // arena block back to it.
        for (u32 i = (u32)0; i < mod.funcs().count(); i = i + (u32)1)
            if (((IRFunc*)mod.funcs().get(i)).name().equals(String.withCString("_xtc_classarray_block")))
                _needsCa = true;
        _needsWeakReg = false;
        _needsWeakUnreg = false;
        _needsItab = false;
        for (u32 f = (u32)0; f < mod.funcs().count(); f = f + (u32)1) {
            IRFunc* fn = (IRFunc*)mod.funcs().get(f);
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                for (u32 i = (u32)0; i < bb.insns().count(); i = i + (u32)1) {
                    u16 op = ((IRInsn*)bb.insns().get(i)).opc();
                    if (op == opRetain
                     || op == opRelease
                     || op == opAutorelease) _needsARC = true;
                    else if (op == opWeakRegister) _needsWeakReg = true;
                    else if (op == opWeakUnregister) _needsWeakUnreg = true;
                    else if (op == opProtoDispatch
                          || op == opProtoLoad) _needsItab = true;
                }
            }
        }
        if (_needsARC) _needsAlloc = true;
        if (hasCSide()) _needsAlloc = true;    // C's allocator (emitCHeap)
        // An app that links libraries carries the ONE runtime for every
        // module — emit and export the whole family (decision 3).
        if (_linkLibs) {
            _needsAlloc = true;
            _needsHeapInfo = true;
            _needsSimd = true;  // a library's par block may size a pointer (#1544)
            _needsFwd = true;   // a library may make forward headers (#636)
            addSuffix(String.withCString("__count__"));
            addSuffix(String.withCString("__dslot__"));
        }
        if (_emitLib) {
            // A library defines only its per-type allocator STUBS; the rest
            // of the runtime family resolves as env imports.
            for (u32 i = (u32)0; i < _newSuffixes.count(); i = i + (u32)1) {
                String* suffix = (String*)_newSuffixes.get(i);
                if (suffix.equals(String.withCString("__count__")) || suffix.equals(String.withCString("__dslot__"))) continue;
                String* n = String.withCString("_xtc_new_");
                n.append(suffix);
                defineFn(n);
            }
        } else if (_needsAlloc) {
            defineFn(String.withCString("_xtc_alloc"));
            defineFn(String.withCString("_xtc_dealloc"));
            defineFn(String.withCString("_xtc_count"));
            defineFn(String.withCString("_xtc_weak_register"));
            defineFn(String.withCString("_xtc_weak_unregister"));
            defineFn(String.withCString("_xtc_weak_load"));
            if (_needsFwd) {
                defineFn(String.withCString("_xtc_fwd_init"));
                defineFn(String.withCString("_xtc_fwd_init_n"));
                defineFn(String.withCString("_xtc_retain_fwd"));
                defineFn(String.withCString("_xtc_release_fwd"));
            }
            if (_needsHeapInfo) {
                defineFn(String.withCString("_xtc_heap_free_bytes"));
                defineFn(String.withCString("_xtc_heap_total_bytes"));
                defineFn(String.withCString("_xtc_heap_largest"));
            }
            if (_needsSimd)
                defineFn(String.withCString("_xtc_simd_span"));
            if (hasSuffix(String.withCString("__dslot__"))) {
                defineFn(String.withCString("_xtc_dealloc_get"));
                defineFn(String.withCString("_xtc_dealloc_set"));
                defineFn(String.withCString("_xtc_alloc_usable"));
            }
            for (u32 i = (u32)0; i < _newSuffixes.count(); i = i + (u32)1) {
                String* suffix = (String*)_newSuffixes.get(i);
                if (suffix.equals(String.withCString("__count__")) || suffix.equals(String.withCString("__dslot__"))) continue;
                String* n = String.withCString("_xtc_new_");
                n.append(suffix);
                defineFn(n);
            }
        }
    }

    // Imports, memory, globals, the funcref table, the declared functypes.
    void emitHeader(String* out)
    {
        Array* impNames = Wasm32.sorted(_importNames);
        for (u32 i = (u32)0; i < impNames.count(); i = i + (u32)1) {
            String* name = (String*)impNames.get(i);
            String* pkg = (String*)_importPkg.get((Hashable*)name);
            String* field = (String*)_importField.get((Hashable*)name);
            out.appendFormat("  (import \"%s\" \"%s\" (func $%s %s))\n",
                             pkg == 0 ? "env" : pkg.cString(), (field == 0 ? name : field).cString(),
                             name.cString(),
                             ((String*)_importSigs.get((Hashable*)name)).cString());
        }
        if (!_threaded)
            out.appendFormat("  (memory (export \"memory\") %lu)\n", _heapBase / (u32)$10000 + (u32)16);
        u32 stackTop = (u32)$10000 + _stackSize;
        u32 stackLow = (u32)$10000;
        if (_threaded) {
            // The main thread's stack; every other thread's instance gets its
            // own stack (from the heap) and id from the loader.
            out.appendFormat("  (global $__sp (export \"__sp\") (mut i32) (i32.const %lu))\n", stackTop);
            out.appendFormat("  (global $__stack_low (export \"__stack_low\") (mut i32) "
                             "(i32.const %lu))\n", stackLow);
            out.appendCString("  (global $__tid (export \"__tid\") (mut i32) (i32.const 1))\n");
            out.appendFormat("  (global $__xt_rt (export \"__xt_rt\") i32 (i32.const %lu))\n", _rtWords);
        } else if (_linkLibs) {
            // Export the surface the loader wires each library to; the
            // libraries import $__sp and $__stack_low as mutable globals.
            out.appendFormat("  (global $__sp (export \"__sp\") (mut i32) (i32.const %lu))\n",
                             stackTop);
            out.appendFormat("  (global $__stack_low (export \"__stack_low\") (mut i32) "
                             "(i32.const %lu))\n", stackLow);
            out.appendFormat("  (global $__data_end (export \"__data_end\") i32 "
                             "(i32.const %lu))\n", _dataEnd);
        } else {
            out.appendFormat("  (global $__sp (mut i32) (i32.const %lu))\n", stackTop);
            out.appendFormat("  (global $__stack_low i32 (i32.const %lu))\n", stackLow);
        }
        // Linking libraries, the loader moves the heap base (and the heap,
        // before anything is allocated) above the last library's data.
        if (_needsAlloc && _linkLibs)
            out.appendFormat("  (global $__heap_base (export \"__heap_base\") (mut i32) (i32.const %lu))\n",
                             _heapBase);
        else if (_needsAlloc)
            out.appendFormat("  (global $__heap_base i32 (i32.const %lu))\n", _heapBase);
        if (_needsAlloc && !_threaded) {
            if (_linkLibs)
                out.appendFormat("  (global $__heap (export \"__heap\") (mut i32) (i32.const %lu))\n", _heapBase);
            else
                out.appendFormat("  (global $__heap (mut i32) (i32.const %lu))\n", _heapBase);
            out.appendCString("  (global $__bins (mut i32) (i32.const 0))\n");
            out.appendCString("  (global $__freed (mut i32) (i32.const 0))\n");
            if (_needsSimd)
                out.appendCString("  (global $__simd (mut i32) (i32.const 0))\n");
        }
        // The vararg pack buffer is each thread's own (#1246): the main
        // thread's is the static one, and the loader gives every thread it
        // starts a buffer of __va_buf_size bytes.
        if (threadVaBuf()) {
            out.appendFormat("  (global $__va_buf (export \"__va_buf\") (mut i32) (i32.const %lu))\n",
                             ((Number*)_symAddr.get((Hashable*)String.withCString("__xtc_va_buf"))).asU32());
            out.appendFormat("  (global $__va_buf_size (export \"__va_buf_size\") i32 (i32.const %lu))\n", _vaBufSize);
        }
        if (_fnTableOrder.count() == (u32)0 && _cNeedsTable)
            out.appendCString("  (table 1 funcref)\n");
        if (_fnTableOrder.count() > (u32)0) {
            // A threaded app's table is exported too: the loader starts a
            // thread by calling its bound method through it, and runs a
            // thread-safe static initialiser through it.
            if (_linkLibs || _threaded || _sinitRun)
                out.appendFormat("  (table (export \"__indirect_function_table\") "
                                 "%lu funcref)\n", _fnTableOrder.count() + (u32)1);
            else
                out.appendFormat("  (table %lu funcref)\n", _fnTableOrder.count() + (u32)1);
            out.appendCString("  (elem (i32.const 1)");
            for (u32 i = (u32)0; i < _fnTableOrder.count(); i = i + (u32)1)
                out.appendFormat(" $%s", ((String*)_fnTableOrder.get(i)).cString());
            out.appendCString(")\n");
        }
        Array* sigKeys = Wasm32.sorted(_indirectKeys);
        for (u32 i = (u32)0; i < sigKeys.count(); i = i + (u32)1) {
            String* sig = (String*)sigKeys.get(i);
            out.appendFormat("  (type $%s (func %s))\n",
                             indirectNameFor(sig).cString(), sig.cString());
        }
    }

    // The entry export: run the module inits, then main.
    // A C program whose main clang compiled (it was left in clang's half):
    // the entry calls it, then exit with its result. False when no C object
    // defines a main.
    bool emitCMainExport(IRModule* mod, String* out)
    {
        for (u32 ci = (u32)0; _cObjs != (Array*)0 && ci < _cObjs.count(); ci = ci + (u32)1) {
            Wasm32CObj* c = (Wasm32CObj*)_cObjs.get(ci);
            for (u32 i = (u32)0; i < c.o.syms().count(); i = i + (u32)1) {
                WasmObjSym* s = (WasmObjSym*)c.o.syms().get(i);
                if (s.kind != (u32)WOBJ_SYM_FUNCTION || !s.defined() || s.local()) continue;
                String* nm = c.o.symName(s);
                bool args = nm.equals(String.withCString("__main_argc_argv"));
                if (!args && !nm.equals(String.withCString("main"))) continue;
                // clang's main(void) becomes __original_main, with a main(argc,
                // argv) and a __main_void that call it; libc's __main_void
                // reaches a main(argc, argv): either way __main_void is the
                // entry when there is one.
                if (isDefined(String.withCString("__main_void"))) {
                    emitCMainVoid(mod, out);
                    return true;
                }
                if (args)
                    out.appendCString("  (func (export \"main\") (param $argc i32) (param $argv i32) (result i32)\n");
                else
                    out.appendCString("  (func (export \"main\") (result i32)\n");
                emitMainTls(out);
                for (u32 m = (u32)0; m < mod.modinits().count(); m = m + (u32)1)
                    out.appendFormat("    call $%s\n", ((String*)mod.modinits().get(m)).cString());
                if (args) out.appendCString("    local.get $argc\n    local.get $argv\n");
                out.appendFormat("    call $%s\n", nm.cString());
                if (isDefined(String.withCString("exit")))
                    out.appendCString("    call $exit\n    unreachable\n");
                out.appendCString("  )\n");
                return true;
            }
        }
        return false;
    }

    // The entry of a C program whose main takes (argc, argv): libc's
    // __main_void (arguments from the host), then exit with main's result.
    void emitCMainVoid(IRModule* mod, String* out)
    {
        out.appendCString("  (func (export \"main\") (result i32)\n");
        emitMainTls(out);
        for (u32 m = (u32)0; m < mod.modinits().count(); m = m + (u32)1)
            out.appendFormat("    call $%s\n", ((String*)mod.modinits().get(m)).cString());
        out.appendCString("    call $__main_void\n");
        if (isDefined(String.withCString("exit")))
            out.appendCString("    call $exit\n    unreachable\n");
        out.appendCString("  )\n");
    }

    void emitMainExport(IRModule* mod, String* out)
    {
        IRFunc* mainFn = (IRFunc*)0;
        for (u32 f = (u32)0; f < mod.funcs().count(); f = f + (u32)1) {
            IRFunc* fn = (IRFunc*)mod.funcs().get(f);
            // C's main(int, char**) is __main_argc_argv on wasm32 (clang's
            // name for it there).
            if (fn.name().equals(String.withCString("main"))
                || fn.name().equals(String.withCString("__main_argc_argv"))) { mainFn = fn; break; }
        }
        if (mainFn == 0 && emitCMainExport(mod, out)) return;
        if (mainFn == 0) {
            // No main: a module another one loads (a plugin). The loader runs
            // its module inits through this before any call.
            if (_emitLib) return;
            out.appendCString("  (func (export \"_xt_init\")\n");
            for (u32 i = (u32)0; i < mod.modinits().count(); i = i + (u32)1)
                out.appendFormat("    call $%s\n",
                                 ((String*)mod.modinits().get(i)).cString());
            out.appendCString("  )\n");
            return;
        }
        // C's main(argc, argv) with its C library: wasi-libc's __main_void
        // fetches the arguments through WASI (args_get) and calls it.
        if (mainFn.name().equals(String.withCString("__main_argc_argv"))
            && isDefined(String.withCString("__main_void"))) {
            emitCMainVoid(mod, out);
            return;
        }
        bool mainReturns = !Wasm32.memOrVoid(mainFn.ret())
                        && !Wasm32.isAggTy(mainFn.ret());
        // (argc, argv) only for a main that takes parameters: the loader builds
        // argv (on the module's heap) only when the export asks for them, so a
        // main(void) program's heap is untouched (#457).
        u32 np = (u32)0;
        for (u32 i = (u32)0; i < mainFn.params().count(); i = i + (u32)1) {
            String* pt0 = ((IRValue*)mainFn.params().get(i)).ty();
            if (!(pt0 != 0 && IRType.is(pt0, tyMem))) np = np + (u32)1;
        }
        if (np > (u32)0)
            out.appendCString("  (func (export \"main\") (param $argc i32) (param $argv i32) (result i32)\n");
        else
            out.appendCString("  (func (export \"main\") (result i32)\n");
        if (_linkLibs && _fixupAddrs.count() > (u32)0)
            out.appendCString("    call $__xtc_fixup_imports\n");
        emitMainTls(out);
        for (u32 i = (u32)0; i < mod.modinits().count(); i = i + (u32)1)
            out.appendFormat("    call $%s\n",
                             ((String*)mod.modinits().get(i)).cString());
        // One zero per DECLARED parameter of main. This wrapper is exported
        // with NO parameters (the generated loader calls `exports.main()`), so
        // whatever main takes has to be supplied here — and it used to supply
        // nothing. `i32 main(i32 argc, u8** argv)` emitted `call $main` on an
        // empty stack and every host rejected the module before running an
        // instruction:
        //     not enough arguments on the stack for call (need 2, got 0)
        // One line of source is enough, so EVERY wasm32 build whose main takes
        // argc/argv was broken (blewit FINDINGS #18b, which read it as a
        // ten-argument-call limit because that is the shape it was found in).
        //
        // argc = 0, argv = NULL: a wasm module has no command line, and a
        // conforming program reads neither when argc is 0. A fake non-null
        // argv would let `argv[0]` return garbage instead of trapping.
        // The memory token is skipped, as the signature emitter skips it.
        //
        // The wrapper takes (argc, argv) from the loader now (#457), which builds
        // argv in linear memory from node's command line (a page: argc 1); main's
        // first two i32 parameters get them. A host that calls exports.main()
        // with nothing passes zeros, the old answer.
        u32 k = (u32)0;
        for (u32 i = (u32)0; i < mainFn.params().count(); i = i + (u32)1) {
            String* pt = ((IRValue*)mainFn.params().get(i)).ty();
            if (pt != 0 && IRType.is(pt, tyMem)) continue;
            String* vt = Wasm32.valType(pt);
            if (k < (u32)2 && vt.equals(String.withCString("i32")))
                out.appendCString(k == (u32)0 ? "    local.get $argc\n" : "    local.get $argv\n");
            else
                out.appendFormat("    %s.const 0\n", vt.cString());
            k = k + (u32)1;
        }
        out.appendFormat("    call $%s\n", mainFn.name().cString());
        if (!mainReturns) out.appendCString("    i32.const 0\n");
        else if (Wasm32.is64Ty(mainFn.ret())) out.appendCString("    i32.wrap_i64\n");
        // A C program with its C library: main's end is exit(main's result),
        // as C's start-up code has it, so atexit handlers run and stdout is
        // flushed; exit ends the run through the host (proc_exit).
        if (_cObjs != (Array*)0 && isDefined(String.withCString("exit")))
            out.appendCString("    call $exit\n    unreachable\n");
        out.appendCString("  )\n");
    }

    void defineFn(String* name)
    {
        if (_definedFns.get((Hashable*)name) == (Object*)0)
            _definedFns.set((Hashable*)name, (Object*)Number.with((u32)1));
    }

    bool isDefined(String* name)
    { return _definedFns.get((Hashable*)name) != (Object*)0; }

    void addSuffix(String* s)
    {
        for (u32 i = (u32)0; i < _newSuffixes.count(); i = i + (u32)1)
            if (((String*)_newSuffixes.get(i)).equals(s)) return;
        _newSuffixes.add((Object*)s);
    }

    bool hasSuffix(String* s)
    {
        for (u32 i = (u32)0; i < _newSuffixes.count(); i = i + (u32)1)
            if (((String*)_newSuffixes.get(i)).equals(s)) return true;
        return false;
    }

    // ── Data placement ───────────────────────────────────────────────────
    void placeData(IRModule* mod)
    {
        for (u32 i = (u32)0; i < mod.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)mod.syms().get(i);
            if (sym.kind() == (u8)SYM_STRINGLIT) {
                Array* bytes = new Array();
                Array* sb = sym.bytes();
                if (sb != 0)
                    for (u32 k = (u32)0; k < sb.count(); k = k + (u32)1)
                        bytes.add(sb.get(k));
                bytes.add((Object*)Number.with((u32)0));      // NUL-terminate
                _symAddr.set((Hashable*)sym.name(), (Object*)Number.with(_dataEnd));
                if (_emitLib) libPlace(bytes, _dataEnd);
                else {
                    String* seg = String.withCString("");
                    seg.appendFormat("  (data (i32.const %lu) \"%s\") ;; %s\n",
                                     _dataEnd, Wasm32.watStringLit(bytes).cString(),
                                     sym.name().cString());
                    _dataSegs.add((Object*)seg);
                }
                _dataEnd = Wasm32.alignUp(_dataEnd + bytes.count(), (u32)8);
            } else if (sym.kind() == (u8)SYM_DATAGLOBAL) {
                if (sym.isExtern()) {
                    // A library-owned global: its address arrives through the
                    // library's exported __addr_ getter (link-libs only).
                    if (_linkLibs) ensureAddrGetterImport(sym);
                    continue;
                }
                u32 size = fieldWidth(sym.globalTy());
                if (size == (u32)0) size = (u32)1;
                if (sym.name().equals(String.withCString("__xtc_va_buf"))) _vaBufSize = size;
                _symAddr.set((Hashable*)sym.name(), (Object*)Number.with(_dataEnd));
                Array* init = sym.bytes();
                if (init != 0 && init.count() > (u32)0) {
                    // An f32 slot narrows the abstract 8-byte double image.
                    if (sym.globalTy() != 0
                        && IRType.is(sym.globalTy(), tyF32)
                        && init.count() == (u32)8) {
                        u64 d = (u64)0;
                        for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                            d = d | ((u64)(((Number*)init.get(k)).asU32() & (u32)$FF)
                                     << ((u64)8 * (u64)k));
                        u32 fb = Wasm32.dblToFltBits(d);
                        Array* nb = new Array();
                        for (u32 k = (u32)0; k < (u32)4; k = k + (u32)1)
                            nb.add((Object*)Number.with((fb >> (k * (u32)8)) & (u32)$FF));
                        init = nb;
                    }
                    if (_emitLib) libPlace(init, _dataEnd);
                    else {
                        String* seg = String.withCString("");
                        seg.appendFormat("  (data (i32.const %lu) \"%s\") ;; %s\n",
                                         _dataEnd, Wasm32.watStringLit(init).cString(),
                                         sym.name().cString());
                        _dataSegs.add((Object*)seg);
                    }
                }
                if (!_emitLib && sym.attr(String.withCString("exported"))) {
                    String* seg = String.withCString("");
                    u32 addr = ((Number*)_symAddr.get((Hashable*)sym.name())).asU32();
                    seg.appendFormat("  (global $__exp_%s (export \"%s\") i32 (i32.const %lu))\n",
                                     sym.name().cString(), sym.name().cString(), addr);
                    _dataSegs.add((Object*)seg);
                }
                // A `static` global is the library's own: no getter (#1635).
                if (_emitLib && !sym.attr(String.withCString("local"))) {
                    _getterNames.add((Object*)sym.name());
                    _getterOffs.add((Object*)Number.with(
                        ((Number*)_symAddr.get((Hashable*)sym.name())).asU32()));
                }
                if ((u64)_dataEnd + (u64)size > (u64)$FFFFFFFF && (u64)_dataEnd + (u64)size > _dataOver)
                    _dataOver = (u64)_dataEnd + (u64)size;
                _dataEnd = Wasm32.alignUp(_dataEnd + size, (u32)8);
            }
        }
        // Vtables: TWO passes — addresses first, words second.
        for (u32 i = (u32)0; i < mod.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)mod.syms().get(i);
            if (sym.kind() != (u8)SYM_VTABLE) continue;
            if (sym.isExtern()) {
                // An imported class's vtable lives IN ITS LIBRARY (the RTTI
                // downcast compares vtable ADDRESSES); reach it through the
                // library's __addr_ getter. A library imports the getter on
                // first reference instead.
                if (_linkLibs) ensureAddrGetterImport(sym);
                continue;
            }
            _symAddr.set((Hashable*)sym.name(), (Object*)Number.with(_dataEnd));
            if (_emitLib) {
                _getterNames.add((Object*)sym.name());
                _getterOffs.add((Object*)Number.with(_dataEnd));
            }
            u32 n = sym.slots() == 0 ? (u32)0 : sym.slots().count();
            _dataEnd = Wasm32.alignUp(_dataEnd + n * (u32)4, (u32)8);
        }
        // A library's standard-library state shared with other libraries
        // (#1696): reached through a word of its own, which its relocations
        // point at its own copy and the loader then at the copy the program
        // uses.
        for (u32 i = (u32)0; _emitLib && i < mod.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)mod.syms().get(i);
            if (sym.isExtern() || !sym.attr(String.withCString("interpose"))) continue;
            if (sym.kind() != (u8)SYM_DATAGLOBAL && sym.kind() != (u8)SYM_VTABLE) continue;
            Number* own = (Number*)_symAddr.get((Hashable*)sym.name());
            if (own == 0) continue;
            _shSlot.set((Hashable*)sym.name(), (Object*)Number.with(_dataEnd));
            _shWords.add((Object*)Number.with(_dataEnd));
            _shNames.add((Object*)sym.name());
            _libRelocAddr.add((Object*)Number.with(_dataEnd));
            _libRelocIsFn.add((Object*)Number.with((u32)0));
            _libRelocVal.add((Object*)own);
            _dataEnd = _dataEnd + (u32)4;
        }
        _dataEnd = Wasm32.alignUp(_dataEnd, (u32)8);
        for (u32 i = (u32)0; i < mod.syms().count(); i = i + (u32)1) {
            IRSymbol* sym = (IRSymbol*)mod.syms().get(i);
            if (sym.kind() != (u8)SYM_VTABLE) continue;
            if (sym.isExtern()) continue;
            Array* entries = sym.slots() == 0 ? new Array() : sym.slots();
            Array* words = new Array();
            u32 vbase = ((Number*)_symAddr.get((Hashable*)sym.name())).asU32();
            for (u32 k = (u32)0; k < entries.count(); k = k + (u32)1) {
                String* e = (String*)entries.get(k);
                u32 w = (u32)0;
                if (e.byteLength() == (u32)0 || e.equals(String.withCString("_"))) w = (u32)0;
                else if (e.hasPrefix(String.withCString("__protoid_"))) {
                    for (u32 c = (u32)10; c < e.byteLength(); c = c + (u32)1) {
                        u8 ch = e.byteAt(c);
                        if (ch < (u8)'0' || ch > (u8)'9') break;
                        w = w * (u32)10 + (u32)(ch - (u8)'0');
                    }
                } else {
                    Number* idx = (Number*)_fnTableIndex.get((Hashable*)e);
                    if (idx != 0) {
                        if (_emitLib) {
                            // A library's index words cannot be computed by a
                            // data segment — zero + __wasm_apply_relocs.
                            w = (u32)0;
                            _libRelocAddr.add((Object*)Number.with(vbase + k * (u32)4));
                            _libRelocIsFn.add((Object*)Number.with((u32)1));
                            _libRelocVal.add((Object*)idx);
                        } else w = idx.asU32();
                    } else {
                        Number* addr = (Number*)_symAddr.get((Hashable*)e);
                        if (addr != 0) {
                            if (_emitLib) {
                                w = (u32)0;
                                _libRelocAddr.add((Object*)Number.with(vbase + k * (u32)4));
                                _libRelocIsFn.add((Object*)Number.with((u32)0));
                                _libRelocVal.add((Object*)addr);
                                // …and bound with the state it names (#1696).
                                if (_shSlot.get((Hashable*)e) != (Object*)0) {
                                    _shWords.add((Object*)Number.with(vbase + k * (u32)4));
                                    _shNames.add((Object*)e);
                                }
                            } else w = addr.asU32();
                        } else {
                            // A word naming ANOTHER module's symbol: an
                            // imported method takes a slot in this module's
                            // own table; another library's data comes from
                            // its __addr_ getter (an app patches the word in
                            // __xtc_fixup_imports, a library in
                            // __wasm_apply_relocs).
                            IRSymbol* ext = symbolNamed(e);
                            if ((_linkLibs || _emitLib) && ext != 0 && ext.isFunc()) {
                                u32 slot = ensureImportedFnSlot(ext);
                                if (_emitLib) {
                                    w = (u32)0;
                                    _libRelocAddr.add((Object*)Number.with(vbase + k * (u32)4));
                                    _libRelocIsFn.add((Object*)Number.with((u32)1));
                                    _libRelocVal.add((Object*)Number.with(slot));
                                } else w = slot;
                            } else if ((_linkLibs || _emitLib) && ext != 0 && ext.isExtern()
                                       && (ext.kind() == (u8)SYM_VTABLE
                                           || ext.kind() == (u8)SYM_DATAGLOBAL)) {
                                ensureAddrGetterImport(ext);
                                w = (u32)0;
                                if (_emitLib) {
                                    _libRelocAddr.add((Object*)Number.with(vbase + k * (u32)4));
                                    _libRelocIsFn.add((Object*)Number.with((u32)2));
                                    _libRelocVal.add((Object*)e);
                                } else {
                                    _fixupAddrs.add((Object*)Number.with(vbase + k * (u32)4));
                                    _fixupNames.add((Object*)e);
                                }
                            } else {
                                // A word that names neither a function nor
                                // data would be a null method slot: refused.
                                Stdio.printf("xcc-cg-wasm32: error: vtable entry '%s' resolves to neither function nor data\n",
                                             e.cString());
                                _fatalImport = true;
                                w = (u32)0;
                            }
                        }
                    }
                }
                words.add((Object*)Number.with(w & (u32)$FF));
                words.add((Object*)Number.with((w >> 8) & (u32)$FF));
                words.add((Object*)Number.with((w >> 16) & (u32)$FF));
                words.add((Object*)Number.with((w >> 24) & (u32)$FF));
            }
            if (_emitLib) libPlace(words, vbase);
            else {
                String* seg = String.withCString("");
                seg.appendFormat("  (data (i32.const %lu) \"%s\") ;; %s\n",
                                 vbase, Wasm32.watStringLit(words).cString(),
                                 sym.name().cString());
                _dataSegs.add((Object*)seg);
            }
        }
        // The words to bind (#1696): a count, then each word's offset and its
        // symbol's name's, then the names; __wasm_apply_relocs hands it to
        // the loader's env.__xcc_std_bind once its relocations are done.
        if (_emitLib && _shWords.count() > (u32)0) {
            u32 n = _shWords.count();
            _shTab = _dataEnd;
            Array* tb = new Array();
            Wasm32.putU32(tb, n);
            u32 nameAt = _shTab + (u32)4 + n * (u32)8;
            for (u32 i = (u32)0; i < n; i = i + (u32)1) {
                Wasm32.putU32(tb, ((Number*)_shWords.get(i)).asU32());
                Wasm32.putU32(tb, nameAt);
                nameAt = nameAt + ((String*)_shNames.get(i)).byteLength() + (u32)1;
            }
            for (u32 i = (u32)0; i < n; i = i + (u32)1) {
                String* nm = (String*)_shNames.get(i);
                for (u32 c = (u32)0; c < nm.byteLength(); c = c + (u32)1)
                    tb.add((Object*)Number.with((u32)nm.byteAt(c)));
                tb.add((Object*)Number.with((u32)0));
            }
            libPlace(tb, _shTab);
            _dataEnd = Wasm32.alignUp(_dataEnd + tb.count(), (u32)8);
            String* bind = String.withCString("__xcc_std_bind");
            _importSigs.set((Hashable*)bind, (Object*)String.withCString("(param i32)"));
            _importNames.add((Object*)bind);
        }
        // Constant-pool entries (string-kind byte images through the boundary).
        for (u32 i = (u32)0; i < mod.consts().count(); i = i + (u32)1) {
            Array* bytes = (Array*)mod.consts().get(i);
            while (_constAddr.count() <= i) _constAddr.add((Object*)0);
            if (bytes == 0 || bytes.count() == (u32)0) continue;
            _constAddr.set(i, (Object*)Number.with(_dataEnd));
            if (_emitLib) libPlace(bytes, _dataEnd);
            else {
                String* seg = String.withCString("");
                seg.appendFormat("  (data (i32.const %lu) \"%s\") ;; const %lu\n",
                                 _dataEnd, Wasm32.watStringLit(bytes).cString(), i);
                _dataSegs.add((Object*)seg);
            }
            _dataEnd = Wasm32.alignUp(_dataEnd + bytes.count(), (u32)8);
        }
    }

    // ── W2 helpers (twins of ensureImportedFnSlot / ensureAddrGetterImport /
    //    signatureFromShell / packageOfSymbol) ─────────────────────────────

    // The package a library-owned symbol rides in (pkg_<X> attribute).
    String* packageOf(IRSymbol* sym)
    {
        Array* keys = sym.extraAttrKeys();
        for (u32 k = (u32)0; k < keys.count(); k = k + (u32)1) {
            String* key = (String*)keys.get(k);
            if (key.hasPrefix(String.withCString("pkg_")) && sym.extraAttrVal(k))
                return key.substringBytes((u32)4, key.byteLength() - (u32)4);
        }
        return String.withCString("env");
    }

    // task #34: a C-variadic import has no single wasm functype (the type
    // was derived from the FIRST call site; other arities left operands on
    // the stack), and wasm32 has no C library to satisfy it anyway.
    void rejectVariadicImport(IRSymbol* sym)
    {
        Stdio.printf("xcc-cg-wasm32: error: '%s' is a C-variadic import — its call sites have no single wasm type, and wasm32 has no C library to satisfy it. Use Stdio.printf, or a fixed-arity #package import.\n",
                     sym.name().cString());
        _fatalImport = true;
    }

    // task #31: the spelled export/import label, when overload mangling
    // renamed the symbol — an expname_<name> attribute key; 0 when absent.
    String* exportNameOf(IRSymbol* sym)
    {
        Array* keys = sym.extraAttrKeys();
        for (u32 k = (u32)0; k < keys.count(); k = k + (u32)1) {
            String* key = (String*)keys.get(k);
            if (key.hasPrefix(String.withCString("expname_")) && sym.extraAttrVal(k))
                return key.substringBytes((u32)8, key.byteLength() - (u32)8);
        }
        return (String*)0;
    }

    // The import signature of a bodyless external's declared signature —
    // `(T, T) -> R` in the IR text. Paren-depth-aware split (Ptr(U8, ...)
    // carries commas), Mem skipped, an Agg return becomes a leading sret.
    String* signatureFromShellSig(String* sig)
    {
        String* params = String.withCString("");
        String* ret = String.withCString("Void");
        if (sig != 0) {
            u32 depth = (u32)0;
            u32 i = (u32)0;
            u32 n = sig.byteLength();
            // between the outer parens, split on top-level ", "
            if (n > (u32)0 && sig.byteAt((u32)0) == (u8)'(') {
                u32 start = (u32)1;
                i = (u32)1;
                depth = (u32)1;
                while (i < n && depth > (u32)0) {
                    u8 c = sig.byteAt(i);
                    if (c == (u8)'(') depth = depth + (u32)1;
                    else if (c == (u8)')') {
                        depth = depth - (u32)1;
                        if (depth == (u32)0) {
                            if (i > start)
                                params = shellParamsFrom(sig.substringBytes(start, i - start));
                        }
                    } else if (c == (u8)',' && depth == (u32)1) {
                        // handled inside shellParamsFrom — nothing here
                    }
                    i = i + (u32)1;
                }
                // ` -> R` follows the closing paren
                if (i + (u32)4 <= n)
                    ret = sig.substringBytes(i + (u32)4, n - i - (u32)4);
            }
        }
        String* out = String.withCString("");
        bool sret = ret.hasPrefix(String.withCString("Agg"))
                 || ret.hasPrefix(String.withCString("("));
        if (sret) out.appendCString("(param i32) ");
        out.append(params);
        if (!sret && !IRType.is(ret, tyVoid)
            && !IRType.is(ret, tyMem))
            out.appendFormat("(result %s)", Wasm32.valType(ret).cString());
        return out.trimmed();
    }

    // The `(param T) ` list for a comma-joined type list (depth-aware).
    String* shellParamsFrom(String* list)
    {
        String* out = String.withCString("");
        u32 depth = (u32)0;
        u32 start = (u32)0;
        u32 n = list.byteLength();
        for (u32 i = (u32)0; i <= n; i = i + (u32)1) {
            bool atEnd = i == n;
            u8 c = atEnd ? (u8)',' : list.byteAt(i);
            if (c == (u8)'(') depth = depth + (u32)1;
            else if (c == (u8)')') depth = depth - (u32)1;
            else if (c == (u8)',' && depth == (u32)0) {
                String* one = list.substringBytes(start, i - start).trimmed();
                if (one.byteLength() > 0 && !IRType.is(one, tyMem)
                    && !one.equals(String.withCString("...")))
                    out.appendFormat("(param %s) ", Wasm32.valType(one).cString());
                start = i + (u32)1;
            }
        }
        return out;
    }

    // link-libs: a slot in the app's own funcref table for an IMPORTED
    // function (dedup'd; registers the import from the declared signature
    // when no call site did). An --emit-lib module does the same for ANOTHER
    // library's function: the slot is in its own elem segment, relative to
    // __table_base like its local functions.
    u32 ensureImportedFnSlot(IRSymbol* sym)
    {
        Number* have = (Number*)_fnTableIndex.get((Hashable*)sym.name());
        if (have != 0) return have.asU32();
        if (_importSigs.get((Hashable*)sym.name()) == (Object*)0) {
            if (sym.variadic() && sym.cabi()) rejectVariadicImport(sym);
            _importSigs.set((Hashable*)sym.name(),
                            (Object*)signatureFromShellSig(sym.signature()));
            _importNames.add((Object*)sym.name());
            String* pkg = packageOf(sym);
            if (!pkg.equals(String.withCString("env")))
                _importPkg.set((Hashable*)sym.name(), (Object*)pkg);
        }
        u32 idx = _fnTableOrder.count() + (_emitLib ? (u32)0 : (u32)1); // app: 0 stays null
        _fnTableIndex.set((Hashable*)sym.name(), (Object*)Number.with(idx));
        _fnTableOrder.add((Object*)sym.name());
        return idx;
    }

    // link-libs: resolve an extern data symbol through an imported
    // `__addr_<name>` getter (first-reference order).
    void ensureAddrGetterImport(IRSymbol* sym)
    {
        if (_externAddrPkg.get((Hashable*)sym.name()) != (Object*)0) return;
        String* pkg = packageOf(sym);
        _externAddrPkg.set((Hashable*)sym.name(), (Object*)pkg);
        _externAddrOrder.add((Object*)sym.name());
        String* impName = String.withCString("__addr_");
        impName.append(sym.name());
        _importSigs.set((Hashable*)impName, (Object*)String.withCString("(result i32)"));
        _importNames.add((Object*)impName);
        if (!pkg.equals(String.withCString("env")))
            _importPkg.set((Hashable*)impName, (Object*)pkg);
    }

    // emit-lib: the per-type allocator stubs (the only locally defined
    // runtime — they bake table indices / element widths).
    void emitLibStubs(String* out)
    {
        Array* sfx = Wasm32.sorted(_newSuffixes);
        for (u32 i = (u32)0; i < sfx.count(); i = i + (u32)1) {
            String* suffix = (String*)sfx.get(i);
            if (suffix.equals(String.withCString("__count__")) || suffix.equals(String.withCString("__dslot__"))) continue;
            u32 w = Wasm32.newWidth(suffix);
            if (w != (u32)0) {
                out.appendFormat(
                "  (func $_xtc_new_%s (export \"_xtc_new_%s\") (param $n i32) (result i32)\n",
                suffix.cString(), suffix.cString());
                out.appendFormat(
                "    local.get $n\n    i32.const %lu\n    i32.const 0\n    call $_xtc_alloc\n  )\n",
                w);
            } else {
                String* dn = String.withString(suffix);
                dn.appendCString("$dealloc");
                Number* de = (Number*)_fnTableIndex.get((Hashable*)dn);
                out.appendFormat(
                "  (func $_xtc_new_%s (export \"_xtc_new_%s\") (param $c i32) (param $s i32) (result i32)\n",
                suffix.cString(), suffix.cString());
                out.appendCString("    local.get $c\n    local.get $s\n");
                if (de != 0)
                    out.appendFormat(
                    "    global.get $__table_base\n    i32.const %lu\n    i32.add\n",
                    de.asU32());
                else
                    out.appendCString("    i32.const 0\n");
                out.appendCString("    call $_xtc_alloc\n  )\n");
            }
        }
    }

    // emit-lib: __addr_ getters + __wasm_apply_relocs (patches the words a
    // data segment cannot compute, then runs the module inits).
    void emitLibTail(String* out, IRModule* mod)
    {
        for (u32 i = (u32)0; i < _getterNames.count(); i = i + (u32)1) {
            String* gn = (String*)_getterNames.get(i);
            out.appendFormat(
            "  (func $__addr_%s (export \"__addr_%s\") (result i32)\n",
            gn.cString(), gn.cString());
            out.appendFormat(
            "    global.get $__memory_base\n    i32.const %lu\n    i32.add\n  )\n",
            ((Number*)_getterOffs.get(i)).asU32());
        }
        out.appendCString("  (func $__wasm_apply_relocs (export \"__wasm_apply_relocs\")\n");
        for (u32 i = (u32)0; i < _libRelocAddr.count(); i = i + (u32)1) {
            u32 kind = ((Number*)_libRelocIsFn.get(i)).asU32();
            if (kind == (u32)2) {
                // Another library's data address, from its __addr_ getter.
                out.appendFormat(
                "    global.get $__memory_base\n    i32.const %lu\n    i32.add\n"
                "    call $__addr_%s\n    i32.store\n",
                ((Number*)_libRelocAddr.get(i)).asU32(),
                ((String*)_libRelocVal.get(i)).cString());
                continue;
            }
            bool isFn = kind != (u32)0;
            out.appendFormat(
            "    global.get $__memory_base\n    i32.const %lu\n    i32.add\n",
            ((Number*)_libRelocAddr.get(i)).asU32());
            out.appendFormat(
            "    global.get $%s\n    i32.const %lu\n    i32.add\n"
            "    i32.store\n",
            isFn ? "__table_base" : "__memory_base",
            ((Number*)_libRelocVal.get(i)).asU32());
        }
        // The shared state's words, bound before the inits use it (#1696).
        if (_shTab != (u32)0)
            out.appendFormat("    global.get $__memory_base\n    i32.const %lu\n    i32.add\n"
                             "    call $__xcc_std_bind\n", _shTab);
        for (u32 i = (u32)0; i < mod.modinits().count(); i = i + (u32)1)
            out.appendFormat("    call $%s\n",
                             ((String*)mod.modinits().get(i)).cString());
        out.appendCString("  )\n");
    }

    // link-libs: patch the app's vtable words that hold LIBRARY data
    // addresses (runs from the exported main wrapper, before the inits).
    void emitAppFixup(String* out)
    {
        out.appendCString("  (func $__xtc_fixup_imports\n");
        for (u32 i = (u32)0; i < _fixupAddrs.count(); i = i + (u32)1) {
            out.appendFormat(
            "    i32.const %lu\n    call $__addr_%s\n    i32.store\n",
            ((Number*)_fixupAddrs.get(i)).asU32(),
            ((String*)_fixupNames.get(i)).cString());
        }
        out.appendCString("  )\n");
    }

    // ── Import signatures ────────────────────────────────────────────────
    String* signatureForCall(IRInsn* insn)
    {
        String* sig = String.withCString("");
        // An aggregate result: the call site pushes a leading sret pointer
        // and takes no result, as the defining module's function is declared.
        bool sret = insn.res() != 0 && Wasm32.isAggTy(insn.res().ty());
        if (sret) sig.appendCString("(param i32) ");
        for (u32 i = (u32)1; i < insn.ops().count(); i = i + (u32)1) {
            IROperand* op = (IROperand*)insn.ops().get(i);
            String* t = Wasm32.tyOfOp(op);
            if (Wasm32.memOrVoid(t)) continue;
            sig.appendFormat("(param %s) ", Wasm32.valType(t).cString());
        }
        if (insn.res() != 0 && !Wasm32.memOrVoid(insn.res().ty()) && !sret)
            sig.appendFormat("(result %s)", Wasm32.valType(insn.res().ty()).cString());
        return sig.trimmed();
    }

    String* indirectNameFor(String* key)
    {
        for (u32 i = (u32)0; i < _indirectKeys.count(); i = i + (u32)1)
            if (((String*)_indirectKeys.get(i)).equals(key))
                return (String*)_indirectNames.get(i);
        return (String*)0;
    }

    // Interned functype for an indirect-call site (sret first when the
    // result is an aggregate).
    String* indirectTypeFor(Array* argTys, String* resTy)
    {
        String* sig = String.withCString("");
        bool sret = resTy != (String*)0 && Wasm32.isAggTy(resTy);
        if (sret) sig.appendCString("(param i32) ");
        for (u32 i = (u32)0; i < argTys.count(); i = i + (u32)1)
            sig.appendFormat("(param %s) ", Wasm32.valType((String*)argTys.get(i)).cString());
        if (resTy != (String*)0 && !Wasm32.memOrVoid(resTy) && !sret)
            sig.appendFormat("(result %s)", Wasm32.valType(resTy).cString());
        String* key = sig.trimmed();
        String* name = indirectNameFor(key);
        if (name == (String*)0) {
            name = String.withCString("it");
            name.appendFormat("%lu", _indirectKeys.count());
            _indirectKeys.add((Object*)key);
            _indirectNames.add((Object*)name);
        }
        return name;
    }

    void collectImports(IRModule* mod)
    {
        for (u32 f = (u32)0; f < mod.funcs().count(); f = f + (u32)1) {
            IRFunc* fn = (IRFunc*)mod.funcs().get(f);
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                u32 total = bb.insns().count() + (bb.term() != 0 ? (u32)1 : (u32)0);
                for (u32 i = (u32)0; i < total; i = i + (u32)1) {
                    IRInsn* insn = i < bb.insns().count()
                        ? (IRInsn*)bb.insns().get(i) : bb.term();
                    u16 op = insn.opc();
                    if (op != opCall
                     && op != opCallCloaked
                     && op != opCallBanked) continue;
                    if (insn.ops().count() < (u32)1) continue;
                    IROperand* callee = (IROperand*)insn.ops().get((u32)0);
                    if (callee.kind() != (u8)OPK_SYM) continue;
                    IRSymbol* sym = symbolNamed(callee.name());
                    if (sym == 0 || isDefined(sym.name())) continue;
                    if (sym.kind() != (u8)SYM_FUNCTION
                     && sym.kind() != (u8)SYM_RUNTIME) continue;
                    if (_importSigs.get((Hashable*)sym.name()) == (Object*)0) {
                        if (sym.variadic() && sym.cabi()) rejectVariadicImport(sym);
                        _importSigs.set((Hashable*)sym.name(),
                                        (Object*)signatureForCall(insn));
                        _importNames.add((Object*)sym.name());
                        Array* keys = sym.extraAttrKeys();
                        for (u32 k = (u32)0; k < keys.count(); k = k + (u32)1) {
                            String* key = (String*)keys.get(k);
                            if (key.hasPrefix(String.withCString("pkg_"))
                                && sym.extraAttrVal(k)) {
                                _importPkg.set((Hashable*)sym.name(),
                                    (Object*)key.substringBytes((u32)4, key.byteLength() - (u32)4));
                                break;
                            }
                        }
                    }
                }
            }
        }
        // A library reaches the APP's runtime through env imports: the
        // direct-`call` families (ARC, weak, the stubs' _xtc_alloc) have no
        // Call insn to derive from — declare their fixed shapes here.
        if (_emitLib) {
            if (_needsARC) {
                libImport(String.withCString("__xtc_retain"),
                          String.withCString("(param i32)"));
                libImport(String.withCString("__xtc_release"),
                          String.withCString("(param i32)"));
            }
            if (_needsWeakReg)
                libImport(String.withCString("_xtc_weak_register"),
                          String.withCString("(param i32) (param i32)"));
            if (_needsWeakUnreg)
                libImport(String.withCString("_xtc_weak_unregister"),
                          String.withCString("(param i32)"));
            if (_needsAlloc)
                libImport(String.withCString("_xtc_alloc"),
                          String.withCString("(param i32) (param i32) (param i32) (result i32)"));
        }
    }

    // Register (or overwrite with the fixed shape) an emit-lib runtime import.
    void libImport(String* name, String* sig)
    {
        if (_importSigs.get((Hashable*)name) == (Object*)0)
            _importNames.add((Object*)name);
        _importSigs.set((Hashable*)name, (Object*)sig);
    }

    // ── Function emission ────────────────────────────────────────────────
    void emitFunction(IRFunc* fn, String* out)
    {
        WasmFnCtx* ctx = new WasmFnCtx();
        ctx._fn = fn;
        u32 nIds = fn.byId().count();
        ctx.sizeTo(nIds);
        ctx._hasSret = Wasm32.isAggTy(fn.ret());

        // Local-name map (-O1+): the rank of every value id that appears in
        // the FINAL body (params included), ascending. Dead registered
        // values (id gaps) get no local, no slot, no name.
        dropRank();
        Array* orderedIds = (Array*)0;
        if (_optLevel >= (u32)1) {
            u32 m0 = nIds == (u32)0 ? (u32)1 : nIds;
            bool* seen = new bool[m0];
            for (u32 i = (u32)0; i < m0; i = i + (u32)1) seen[i] = false;
            for (u32 i = (u32)0; i < fn.params().count(); i = i + (u32)1)
                if (i < nIds) seen[i] = true;
            for (u32 b = (u32)0; b < fn.blocks().count(); b = b + (u32)1) {
                IRBlock* bb = (IRBlock*)fn.blocks().get(b);
                markSeen(seen, nIds, bb.phis());
                markSeen(seen, nIds, bb.insns());
                if (bb.term() != 0) markSeenOne(seen, nIds, bb.term());
            }
            orderedIds = new Array();
            _vRank = new u32[m0];
            _vRankN = nIds;
            for (u32 i = (u32)0; i < m0; i = i + (u32)1) _vRank[i] = (u32)$FFFFFFFF;
            u32 r = (u32)0;
            for (u32 i = (u32)0; i < nIds; i = i + (u32)1) {
                if (!seen[i]) continue;
                _vRank[i] = r;
                r = r + (u32)1;
                orderedIds.add((Object*)Number.with(i));
            }
            delete seen;
        }

        // Pinned locals RE-LAID at wasm widths, then one slot per Agg value.
        u32 frame = (u32)0;
        for (u32 i = (u32)0; i < fn.pinned().count(); i = i + (u32)1) {
            IRPinned* pl = (IRPinned*)fn.pinned().get(i);
            u32 w = fieldWidth(pl.ty());
            if (w == (u32)0) w = (u32)4;
            u32 a = w >= (u32)8 ? (u32)8 : (w >= (u32)4 ? (u32)4 : (w >= (u32)2 ? (u32)2 : (u32)1));
            frame = Wasm32.alignUp(frame, a);
            u32 vid = pl.val().pid();
            // A pinned local the optimiser removed from the body keeps its
            // frame bytes but gets no slot: its value is no longer the
            // function's, and its stale id must not name another value — it
            // read as 0 and seeded `self` with a frame address (uxkit/037).
            if (vid < nIds && fn.valueWithId(vid) == pl.val()) {
                if (ctx._pinnedOff[vid] == (u32)$FFFFFFFF)
                    ctx._pinnedKeys.add((Object*)Number.with(vid));
                ctx._pinnedOff[vid] = frame;
            }
            frame = frame + w;
        }
        frame = Wasm32.alignUp(frame, (u32)8);
        // -O1+: only ids in the final body get slots (orderedIds, ascending);
        // -O0: every registered id, exactly as before.
        u32 slotIdCount = orderedIds != 0 ? orderedIds.count() : nIds;
        for (u32 si = (u32)0; si < slotIdCount; si = si + (u32)1) {
            u32 vid = orderedIds != 0 ? ((Number*)orderedIds.get(si)).asU32() : si;
            IRValue* v = fn.valueWithId(vid);
            if (v == 0 || !Wasm32.isAggTy(v.ty())) continue;
            if (ctx._pinnedOff[vid] != (u32)$FFFFFFFF) continue;
            if (vid < fn.params().count()) continue;    // params arrive as an address
            ctx._aggSlot[vid] = frame;
            ctx._aggKeys.add((Object*)Number.with(vid));
            frame = Wasm32.alignUp(frame + aggSize(layoutOf(v.ty())), (u32)8);
        }
        ctx._frameSize = Wasm32.alignUp(frame, (u32)16);

        // Local numbers: colour the values of the final body by live range
        // (#2164). Sets _vRank (id → local number) and returns the local
        // declarations in creation order; parameters keep their wasm param
        // names.
        Array* localDecls = assignLocals(fn, ctx, orderedIds);

        // Signature. Params ARE locals 0..n-1; Mem gets no wasm param.
        // --emit-lib: every defined function IS the public surface.
        IRSymbol* fnSym = symbolNamed(fn.name());
        // A C program's main has external linkage, but "main" is the entry
        // wrapper's export (emitMainExport).
        bool exported = _emitLib
                     || (fnSym != 0 && fnSym.attr(String.withCString("exported"))
                         && !fn.name().equals(String.withCString("main"))
                         && !fn.name().equals(String.withCString("__main_argc_argv")));
        out.appendFormat("  (func $%s", fn.name().cString());
        if (exported) {
            String* lbl = fnSym == 0 ? (String*)0 : exportNameOf(fnSym);
            out.appendFormat(" (export \"%s\")",
                             (lbl == 0 ? fn.name() : lbl).cString());
        }
        if (ctx._hasSret) out.appendCString(" (param $sret i32)");
        u32 nParams = fn.params().count();
        for (u32 i = (u32)0; i < nParams; i = i + (u32)1) {
            String* pt = ((IRValue*)fn.params().get(i)).ty();
            if (pt != 0 && IRType.is(pt, tyMem)) continue;
            out.appendFormat(" (param $v%lu %s)", vnum(i), Wasm32.valType(pt).cString());
            if (i < nIds) ctx._declared[i] = true;
        }
        bool scalarRet = !Wasm32.memOrVoid(fn.ret()) && !Wasm32.isAggTy(fn.ret());
        if (scalarRet) out.appendFormat(" (result %s)", Wasm32.valType(fn.ret()).cString());
        out.appendCString("\n");

        // Control-flow mode. -O0 (and any function the plan rejects) keeps
        // the bring-up dispatch loop — the wasm-diff oracle form, byte for
        // byte. -O1+ emits real nested block/loop/if from the dominator
        // tree; $pc exists only in dispatch mode.
        WasmCFGPlan* plan = (WasmCFGPlan*)0;
        if (_optLevel >= (u32)1) plan = structurePlan(fn);

        // Locals: $pc (dispatch mode only) + $fp, then the coloured value
        // locals from assignLocals.
        if (plan != 0) out.appendCString("    (local $fp i32)\n");
        else           out.appendCString("    (local $pc i32) (local $fp i32)\n");
        for (u32 di = (u32)0; di < localDecls.count(); di = di + (u32)1)
            out.append((String*)localDecls.get(di));

        // Prologue: push the shadow frame, trap on overflow, zero it, and
        // seed the address locals — in the ORIGINAL's dictionary order.
        if (ctx._frameSize != (u32)0) {
            out.appendFormat("    global.get $__sp\n    i32.const %lu\n    i32.sub\n", ctx._frameSize);
            out.appendCString("    local.tee $fp\n    global.get $__stack_low\n");
            out.appendCString("    i32.lt_u\n    if\n      unreachable\n    end\n");
            out.appendCString("    local.get $fp\n    global.set $__sp\n");
            out.appendFormat("    local.get $fp\n    i32.const 0\n    i32.const %lu\n", ctx._frameSize);
            out.appendCString("    memory.fill\n");
        } else {
            out.appendCString("    global.get $__sp\n    local.set $fp\n");
        }
        Array* pOrder = Wasm32.ascendingKeys(ctx._pinnedKeys);
        for (u32 i = (u32)0; i < pOrder.count(); i = i + (u32)1) {
            u32 vid = ((Number*)pOrder.get(i)).asU32();
            if (vid >= nIds || !ctx._declared[vid]) continue;
            out.appendFormat("    local.get $fp\n    i32.const %lu\n    i32.add\n",
                             ctx._pinnedOff[vid]);
            out.appendFormat("    local.set $v%lu\n", vnum(vid));
        }
        Array* aOrder = Wasm32.ascendingKeys(ctx._aggKeys);
        for (u32 i = (u32)0; i < aOrder.count(); i = i + (u32)1) {
            u32 vid = ((Number*)aOrder.get(i)).asU32();
            if (vid >= nIds || !ctx._declared[vid]) continue;
            out.appendFormat("    local.get $fp\n    i32.const %lu\n    i32.add\n",
                             ctx._aggSlot[vid]);
            out.appendFormat("    local.set $v%lu\n", vnum(vid));
        }

        // Structured mode: the dominator-tree walk from the entry. Every
        // path ends in return/unreachable/br; the trailing `unreachable`
        // only satisfies the validator (as it does after the dispatch loop).
        if (plan != 0) {
            emitStructuredTree((u32)0, plan, fn, ctx, out);
            out.appendCString("    unreachable\n  )\n");
            plan.dropSlots();
            ctx.dropSlots();
            dropRank();
            return;
        }

        // The dispatch loop: one arm per IR block, $pc selects.
        u32 n = fn.blocks().count();
        out.appendCString("    loop $dispatch\n");
        for (u32 i = n; i > (u32)0; i = i - (u32)1)
            out.appendFormat("    block $B%lu\n", i - (u32)1);
        out.appendCString("    local.get $pc\n    br_table");
        for (u32 i = (u32)0; i < n; i = i + (u32)1) out.appendFormat(" $B%lu", i);
        out.appendFormat(" $B%lu\n", n - (u32)1);
        for (u32 i = (u32)0; i < n; i = i + (u32)1) {
            IRBlock* b = (IRBlock*)fn.blocks().get(i);
            out.appendFormat("    end ;; $B%lu — %s\n", i,
                             b.name() == 0 ? "?" : b.name().cString());
            IRInsn* tail = tailCallableInsn(b, fn, ctx);
            for (u32 k = (u32)0; k < b.insns().count(); k = k + (u32)1) {
                IRInsn* one = (IRInsn*)b.insns().get(k);
                if (one == tail) continue;   // fused into return_call below
                emitInsn(one, fn, ctx, out);
            }
            if (tail != (IRInsn*)0) emitTailCall(tail, fn, ctx, out);
            else emitTerminator(b.term(), b, fn, ctx, out);
        }
        out.appendCString("    end ;; loop $dispatch\n    unreachable\n  )\n");
        ctx.dropSlots();
        dropRank();
    }

    // ── Operand loading ──────────────────────────────────────────────────
    // Push a branch or select condition as the i32 that `if` and `select`
    // take. An i64, f32 or f64 condition is tested against zero in its own
    // type: pushed as it was, it made a module that does not validate (bug
    // 293).
    void pushCondition(IROperand* op, String* out)
    {
        pushOperand(op, out);
        String* vt = Wasm32.valType(tyOfOp(op));
        if (vt.equals(String.withCString("i64")) || vt.equals(String.withCString("f32"))
         || vt.equals(String.withCString("f64")))
            out.appendFormat("    %s.const 0\n    %s.ne\n", vt.cString(), vt.cString());
    }

    // An operand of an integer operation of type `ty`: an integer
    // immediate at that width, whatever its own type says. Narrowing
    // (OptNarrow) keeps a wide constant in an op it narrows, Trunc(And(x,
    // 65535:I64)) becoming And(x, 65535:I64) at I32, which was i64.const in
    // an i32.and: a module every runtime refuses (SQLite on wasm32, #1092).
    void pushOperandAs(IROperand* op, String* ty, String* out)
    {
        if (op.kind() == (u8)OPK_IMMI && ty != (String*)0
            && !(op.ty() != (String*)0 && (IRType.is(op.ty(), tyF64) || IRType.is(op.ty(), tyF32)))) {
            if (Wasm32.is64Ty(ty))
                out.appendFormat("    i64.const %s\n", String.withI64(op.imm()).cString());
            else
                out.appendFormat("    i32.const %ld\n", (i32)op.imm());
            return;
        }
        pushOperand(op, out);
    }

    void pushOperand(IROperand* op, String* out)
    {
        u8 k = op.kind();
        if (k == (u8)OPK_USE) {
            out.appendFormat("    local.get $v%lu\n", vnum(op.val() == 0 ? (u32)0 : op.val().pid()));
            return;
        }
        if (k == (u8)OPK_IMMI) {
            // An INTEGER immediate can carry a FLOAT type — `Const #0:F64` is
            // how a double zero is lowered — and it must become a float
            // constant, or the module is `i32.const 0` into an f64 local:
            // invalid, refused by every runtime at load (bug 131). Mirrors
            // the reference's `f64.const %a` of the value as a double.
            if (op.ty() != (String*)0 && IRType.is(op.ty(), tyF64)) {
                out.appendFormat("    f64.const %s\n", Wasm32.hexFloat(Wasm32.dblBitsOfInt(op.imm())).cString());
                return;
            }
            if (op.ty() != (String*)0 && IRType.is(op.ty(), tyF32)) {
                out.appendFormat("    f32.const %s\n", Wasm32.hexFloat(Wasm32.fltToDblBits(Wasm32.fltBitsOfInt(op.imm()))).cString());
                return;
            }
            if (Wasm32.is64Ty(op.ty()))
                out.appendFormat("    i64.const %s\n", String.withI64(op.imm()).cString());
            else
                out.appendFormat("    i32.const %ld\n", (i32)op.imm());
            return;
        }
        if (k == (u8)OPK_IMMF) {
            u64 bits = Wasm32.bitsOfHex(op.fpHex());
            if (op.ty() != 0 && IRType.is(op.ty(), tyF32)) {
                u64 nb = Wasm32.fltToDblBits(Wasm32.dblToFltBits(bits));
                out.appendFormat("    f32.const %s\n", Wasm32.hexFloat(nb).cString());
            } else {
                out.appendFormat("    f64.const %s\n", Wasm32.hexFloat(bits).cString());
            }
            return;
        }
        if (k == (u8)OPK_SYM) {
            IRSymbol* sym = symbolNamed(op.name());
            Number* addr = sym == 0 ? (Number*)0 : (Number*)_symAddr.get((Hashable*)sym.name());
            // A C global the module declares no symbol for (clang's half
            // defines it): its address by name (#1092).
            if (sym == 0 && _cObjs != (Array*)0 && op.name() != (String*)0) {
                addr = (Number*)_symAddr.get((Hashable*)op.name());
                if (addr == 0 && _cSynth != (Map*)0) addr = (Number*)_cSynth.get((Hashable*)op.name());
                if (addr != 0) {
                    if (_emitLib)
                        out.appendFormat("    global.get $__memory_base\n    i32.const %lu\n    i32.add ;; &%s\n",
                                         addr.asU32(), op.name().cString());
                    else
                        out.appendFormat("    i32.const %lu ;; &%s\n", addr.asU32(), op.name().cString());
                    return;
                }
                Number* fi = (Number*)_fnTableIndex.get((Hashable*)op.name());
                if (fi != 0) {
                    if (_emitLib)
                        out.appendFormat("    global.get $__table_base\n    i32.const %lu\n    i32.add ;; table:%s\n",
                                         fi.asU32(), op.name().cString());
                    else
                        out.appendFormat("    i32.const %lu ;; table:%s\n", fi.asU32(), op.name().cString());
                    return;
                }
                cObjFail(String.withFormat("the address of '%s', which nothing in the program defines", op.name().cString()));
                out.appendCString("    i32.const 0\n");
                return;
            }
            Number* fnIdx = sym == 0 ? (Number*)0 : (Number*)_fnTableIndex.get((Hashable*)sym.name());
            if (addr != 0 && threadVaBuf() && sym.name().equals(String.withCString("__xtc_va_buf")))
                out.appendCString("    global.get $__va_buf ;; &__xtc_va_buf\n");
            else if (addr != 0 && _emitLib && _shSlot.get((Hashable*)sym.name()) != (Object*)0)
                // Shared with other libraries (#1696): from this library's word for it.
                out.appendFormat("    global.get $__memory_base\n"
                                 "    i32.const %lu\n    i32.add\n    i32.load ;; &%s (shared)\n",
                                 ((Number*)_shSlot.get((Hashable*)sym.name())).asU32(), sym.name().cString());
            else if (addr != 0) {
                if (_emitLib)
                    out.appendFormat("    global.get $__memory_base\n"
                                     "    i32.const %lu\n    i32.add ;; &%s\n",
                                     addr.asU32(), sym.name().cString());
                else
                    out.appendFormat("    i32.const %lu ;; &%s\n",
                                     addr.asU32(), sym.name().cString());
            } else if (fnIdx != 0) {
                if (_emitLib)
                    out.appendFormat("    global.get $__table_base\n"
                                     "    i32.const %lu\n    i32.add ;; table:%s\n",
                                     fnIdx.asU32(), sym.name().cString());
                else
                    out.appendFormat("    i32.const %lu ;; table:%s\n",
                                     fnIdx.asU32(), sym.name().cString());
            } else if ((_linkLibs || _emitLib) && sym != 0 && sym.isExtern()
                       && (sym.kind() == (u8)SYM_VTABLE
                           || sym.kind() == (u8)SYM_DATAGLOBAL)) {
                ensureAddrGetterImport(sym);
                out.appendFormat("    call $__addr_%s ;; &%s (import)\n",
                                 sym.name().cString(), sym.name().cString());
            } else if ((_linkLibs || _emitLib) && sym != 0 && sym.isFunc()
                       && !isDefined(sym.name())) {
                u32 slot = ensureImportedFnSlot(sym);
                if (_emitLib)
                    out.appendFormat("    global.get $__table_base\n"
                                     "    i32.const %lu\n    i32.add ;; table:%s (import)\n",
                                     slot, sym.name().cString());
                else
                    out.appendFormat("    i32.const %lu ;; table:%s (import)\n",
                                     slot, sym.name().cString());
            } else
                out.appendCString("    i32.const 0\n");
            return;
        }
        if (k == (u8)OPK_CPOOL) {
            Number* addr = op.cid() < _constAddr.count()
                ? (Number*)_constAddr.get(op.cid()) : (Number*)0;
            if (_emitLib)
                out.appendFormat("    global.get $__memory_base\n"
                                 "    i32.const %lu\n    i32.add ;; const pool\n",
                                 addr == 0 ? (u32)0 : addr.asU32());
            else
                out.appendFormat("    i32.const %lu ;; const pool\n",
                                 addr == 0 ? (u32)0 : addr.asU32());
            return;
        }
        out.appendCString("    i32.const 0 ;; TODO operand kind\n");
    }

    void setResult(IRValue* res, bool canon, String* out)
    {
        if (res == 0 || Wasm32.memOrVoid(res.ty())) {
            out.appendCString("    drop\n");
            return;
        }
        if (canon) {
            String* c = Wasm32.canonSuffix(res.ty());
            if (c != 0) out.append(c);
        }
        out.appendFormat("    local.set $v%lu\n", vnum(res.pid()));
    }

    // A shift/rotate count must match the operation width.
    void widenCount(IROperand* count, String* p, String* out)
    {
        if (!p.equals(String.withCString("i64"))) return;
        if (!Wasm32.is64Ty(Wasm32.tyOfOp(count)))
            out.appendCString("    i64.extend_i32_u\n");
    }

    // ── Instructions ─────────────────────────────────────────────────────
    void emitInsn(IRInsn* insn, IRFunc* fn, WasmFnCtx* ctx, String* out)
    {
        u16 op = insn.opc();
        if (emitCore(insn, op, out)) return;
        if (emitShifts(insn, op, out)) return;
        if (emitCmpSel(insn, op, out)) return;
        if (emitFloat(insn, op, out)) return;
        if (emitCasts(insn, op, out)) return;
        if (emitMemoryOps(insn, op, out)) return;
        if (emitAggOps(insn, op, out)) return;
        if (emitCalls(insn, op, out)) return;
        if (emitArc(insn, op, out)) return;
        if (emitVector(insn, op, out)) return;
        // Unknown: placeholder, matching the original's default arm.
        IRValue* res = insn.res();
        if (res != 0 && !Wasm32.memOrVoid(res.ty())) {
            out.appendFormat("    %s.const 0\n", Wasm32.valType(res.ty()).cString());
            setResult(res, false, out);
        }
    }

    // ── SIMD (V* from the vectoriser) → wasm v128 ────────────────────────
    bool emitVector(IRInsn* insn, u16 op, String* out)
    {
        String* nm = IROp.name(op);
        if (nm.byteLength() < 2 || nm.byteAt(0) != 'V') return false;
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opVLoad) {
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    v128.load\n");
            setResult(res, false, out);
            return true;
        }
        if (op == opVStore) {
            if (ops.count() < (u32)2) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand((IROperand*)ops.get((u32)1), out);
            out.appendCString("    v128.store\n");
            return true;
        }
        if (op == opVSplat) {
            if (res == 0 || ops.count() < (u32)1) return true;
            String* shape = Wasm32.laneShape(Wasm32.laneOf(res.ty()));
            if (shape == (String*)0) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    %s.splat\n", shape.cString());
            setResult(res, false, out);
            return true;
        }
        if (op == opVAdd || op == opVSub
         || op == opVMul || op == opVAnd
         || op == opVOr  || op == opVXor) {
            if (res == 0 || ops.count() < (u32)2) return true;
            bool bitwise = op == opVAnd
                        || op == opVOr
                        || op == opVXor;
            String* lane = Wasm32.laneOf(res.ty());
            bool lane8 = lane != (String*)0 && (IRType.is(lane, tyI8)
                                             || IRType.is(lane, tyU8));
            if (op == opVMul && lane8) {
                // wasm has no i8x16.mul: widen both to i16x8 (low/high
                // halves), multiply there, and take each 16-bit product's
                // LOW byte back — exact wrapping u8*u8/i8*i8.
                pushOperand((IROperand*)ops.get((u32)0), out);
                out.appendCString("    i16x8.extend_low_i8x16_u\n");
                pushOperand((IROperand*)ops.get((u32)1), out);
                out.appendCString("    i16x8.extend_low_i8x16_u\n    i16x8.mul\n");
                pushOperand((IROperand*)ops.get((u32)0), out);
                out.appendCString("    i16x8.extend_high_i8x16_u\n");
                pushOperand((IROperand*)ops.get((u32)1), out);
                out.appendCString("    i16x8.extend_high_i8x16_u\n    i16x8.mul\n");
                out.appendCString("    i8x16.shuffle 0 2 4 6 8 10 12 14 16 18 20 22 24 26 28 30\n");
                setResult(res, false, out);
                return true;
            }
            String* shape = bitwise ? (String*)0 : Wasm32.laneShape(lane);
            if (!bitwise && shape == (String*)0) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand((IROperand*)ops.get((u32)1), out);
            if (bitwise)
                out.appendFormat("    v128.%s\n",
                    op == opVAnd ? "and"
                  : op == opVOr  ? "or" : "xor");
            else
                out.appendFormat("    %s.%s\n", shape.cString(),
                    op == opVAdd ? "add"
                  : op == opVSub ? "sub" : "mul");
            setResult(res, false, out);
            return true;
        }
        if (op == opVMax || op == opVMin) {
            if (res == 0 || ops.count() < (u32)2) return true;
            String* lane = Wasm32.laneOf(res.ty());
            String* shape = Wasm32.laneShape(lane);
            if (shape == (String*)0) return true;
            bool flt = lane != (String*)0 && IRType.is(lane, tyF32);
            bool sgn = Wasm32.isSignedTy(lane);
            String* mn = op == opVMax
                ? (flt ? String.withCString("max")
                       : (sgn ? String.withCString("max_s") : String.withCString("max_u")))
                : (flt ? String.withCString("min")
                       : (sgn ? String.withCString("min_s") : String.withCString("min_u")));
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand((IROperand*)ops.get((u32)1), out);
            out.appendFormat("    %s.%s\n", shape.cString(), mn.cString());
            setResult(res, false, out);
            return true;
        }
        if (op == opVICmp) {
            if (res == 0 || ops.count() < (u32)2) return true;
            String* shape = Wasm32.laneShape(Wasm32.laneOf(res.ty()));
            if (shape == (String*)0) return true;
            String* pred = insn.pred() == 0 ? String.withCString("EQ") : insn.pred();
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand((IROperand*)ops.get((u32)1), out);
            out.appendFormat("    %s.%s\n", shape.cString(), cmpMn(Wasm32.icmpMn(pred), pred).cString());
            setResult(res, false, out);
            return true;
        }
        if (op == opVAddLP) {
            if (res == 0 || ops.count() < (u32)1) return true;
            IROperand* src = (IROperand*)ops.get((u32)0);
            String* lane = Wasm32.laneOf(Wasm32.tyOfOp(src));
            bool lane8 = lane != (String*)0 && (IRType.is(lane, tyI8)
                                             || IRType.is(lane, tyU8));
            pushOperand(src, out);
            out.appendCString(lane8 ? "    i16x8.extadd_pairwise_i8x16_u\n"
                                    : "    i32x4.extadd_pairwise_i16x8_u\n");
            setResult(res, false, out);
            return true;
        }
        if (op == opVReduceAdd) {
            // i32/u32 lanes (.4s) by construction; wasm has no horizontal
            // add — extract the four lanes and chain scalar adds.
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    i32x4.extract_lane 0\n");
            for (u32 k = (u32)1; k <= (u32)3; k = k + (u32)1) {
                pushOperand((IROperand*)ops.get((u32)0), out);
                out.appendFormat("    i32x4.extract_lane %lu\n    i32.add\n", k);
            }
            setResult(res, false, out);
            return true;
        }
        if (op == opVReduceMax || op == opVReduceMin) {
            // Seed the result local with lane 0, then fold lanes 1..3
            // through `select` (each lane is extracted twice — the running
            // value lives in the result local, so no scratch local).
            if (res == 0 || ops.count() < (u32)1) return true;
            bool sgn = Wasm32.isSignedTy(res.ty());
            String* cmp = op == opVReduceMax
                ? (sgn ? String.withCString("gt_s") : String.withCString("gt_u"))
                : (sgn ? String.withCString("lt_s") : String.withCString("lt_u"));
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    i32x4.extract_lane 0\n    local.set $v%lu\n",
                             vnum(res.pid()));
            for (u32 k = (u32)1; k <= (u32)3; k = k + (u32)1) {
                out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
                pushOperand((IROperand*)ops.get((u32)0), out);
                out.appendFormat("    i32x4.extract_lane %lu\n", k);
                out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
                pushOperand((IROperand*)ops.get((u32)0), out);
                out.appendFormat("    i32x4.extract_lane %lu\n", k);
                out.appendFormat("    i32.%s\n    select\n    local.set $v%lu\n",
                                 cmp.cString(), vnum(res.pid()));
            }
            return true;
        }
        return false;
    }

    static String* intBinMn(u16 op)
    {
        if (op == opAdd) return String.withCString("add");
        if (op == opSub) return String.withCString("sub");
        if (op == opMul) return String.withCString("mul");
        if (op == opAnd) return String.withCString("and");
        if (op == opOr)  return String.withCString("or");
        if (op == opXor) return String.withCString("xor");
        return (String*)0;
    }

    static String* icmpMn(String* p)
    {
        if (p.equals(String.withCString("EQ")))  return String.withCString("eq");
        if (p.equals(String.withCString("NE")))  return String.withCString("ne");
        if (p.equals(String.withCString("SLT"))) return String.withCString("lt_s");
        if (p.equals(String.withCString("SGT"))) return String.withCString("gt_s");
        if (p.equals(String.withCString("SLE"))) return String.withCString("le_s");
        if (p.equals(String.withCString("SGE"))) return String.withCString("ge_s");
        if (p.equals(String.withCString("ULT"))) return String.withCString("lt_u");
        if (p.equals(String.withCString("UGT"))) return String.withCString("gt_u");
        if (p.equals(String.withCString("ULE"))) return String.withCString("le_u");
        if (p.equals(String.withCString("UGE"))) return String.withCString("ge_u");
        return (String*)0;
    }

    // A predicate with no wasm mnemonic (LLVM's unordered and ordered/
    // unordered tests, say) is refused rather than compared as `eq`.
    String* cmpMn(String* mn, String* pred)
    {
        if (mn != (String*)0) return mn;
        Stdio.printf("xcc-cg-wasm32: error: compare predicate %s has no wasm lowering\n",
                     pred == (String*)0 ? "(none)" : pred.cString());
        _fatalImport = true;
        return String.withCString("eq");
    }

    static bool icmpUnsigned(String* p)
    {
        return p.equals(String.withCString("ULT")) || p.equals(String.withCString("UGT"))
            || p.equals(String.withCString("ULE")) || p.equals(String.withCString("UGE"));
    }

    static String* fcmpMn(String* p)
    {
        if (p.equals(String.withCString("OEQ"))) return String.withCString("eq");
        if (p.equals(String.withCString("ONE"))) return String.withCString("ne");
        if (p.equals(String.withCString("OLT"))) return String.withCString("lt");
        if (p.equals(String.withCString("OGT"))) return String.withCString("gt");
        if (p.equals(String.withCString("OLE"))) return String.withCString("le");
        if (p.equals(String.withCString("OGE"))) return String.withCString("ge");
        return (String*)0;
    }

    bool emitCore(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opConst) {
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            setResult(res, true, out);
            return true;
        }
        if (op == opCopy || op == opBitcast
         || op == opIntToPtr || op == opPtrToInt) {
            if (res == 0 || ops.count() < (u32)1) return true;
            IROperand* src = (IROperand*)ops.get((u32)0);
            String* st = Wasm32.tyOfOp(src);
            pushOperand(src, out);
            String* from = Wasm32.valType(st);
            String* to = Wasm32.valType(res.ty());
            if (!from.equals(to)) {
                if (from.equals(String.withCString("f32")) && to.equals(String.withCString("i32")))
                    out.appendCString("    i32.reinterpret_f32\n");
                else if (from.equals(String.withCString("i32")) && to.equals(String.withCString("f32")))
                    out.appendCString("    f32.reinterpret_i32\n");
                else if (from.equals(String.withCString("f64")) && to.equals(String.withCString("i64")))
                    out.appendCString("    i64.reinterpret_f64\n");
                else if (from.equals(String.withCString("i64")) && to.equals(String.withCString("f64")))
                    out.appendCString("    f64.reinterpret_i64\n");
                else if (from.equals(String.withCString("i64")) && to.equals(String.withCString("i32")))
                    out.appendCString("    i32.wrap_i64\n");
                else if (from.equals(String.withCString("i32")) && to.equals(String.withCString("i64")))
                    out.appendCString("    i64.extend_i32_u\n");
            }
            setResult(res, op != opCopy, out);
            return true;
        }
        String* mn = Wasm32.intBinMn(op);
        if (mn != (String*)0) {
            if (res == 0 || ops.count() < (u32)2) return true;
            pushOperandAs((IROperand*)ops.get((u32)0), res.ty(), out);
            pushOperandAs((IROperand*)ops.get((u32)1), res.ty(), out);
            out.appendFormat("    %s.%s\n", Wasm32.valType(res.ty()).cString(), mn.cString());
            setResult(res, true, out);
            return true;
        }
        if (op == opSDiv || op == opUDiv
         || op == opSRem || op == opURem) {
            if (res == 0 || ops.count() < (u32)2) return true;
            String* m = op == opSDiv ? String.withCString("div_s")
                      : op == opUDiv ? String.withCString("div_u")
                      : op == opSRem ? String.withCString("rem_s")
                      : String.withCString("rem_u");
            String* T = Wasm32.valType(res.ty());
            IROperand* a = (IROperand*)ops.get((u32)0);
            IROperand* b = (IROperand*)ops.get((u32)1);
            // The most negative value divided by -1 wraps (the quotient is the
            // dividend), where div_s traps; rem_s already gives 0. A divisor
            // of -1 negates instead: cond ? 0 - a : a / (cond ? 1 : b). A
            // constant divisor other than -1 needs no check.
            if (op == opSDiv && b.kind() == (u8)OPK_IMMI) {
                bool m1 = Wasm32.is64Ty(res.ty()) ? b.imm() == (i64)-1 : (i32)b.imm() == (i32)-1;
                if (m1) {
                    out.appendFormat("    %s.const 0\n", T.cString());
                    pushOperand(a, out);
                    out.appendFormat("    %s.sub\n", T.cString());
                    setResult(res, true, out);
                    return true;
                }
            }
            else if (op == opSDiv) {
                out.appendFormat("    %s.const 0\n", T.cString());
                pushOperand(a, out);
                out.appendFormat("    %s.sub\n", T.cString());
                pushOperand(a, out);
                out.appendFormat("    %s.const 1\n", T.cString());
                pushOperand(b, out);
                pushOperand(b, out);
                out.appendFormat("    %s.const -1\n    %s.eq\n    select\n", T.cString(), T.cString());
                out.appendFormat("    %s.div_s\n", T.cString());
                pushOperand(b, out);
                out.appendFormat("    %s.const -1\n    %s.eq\n    select\n", T.cString(), T.cString());
                setResult(res, true, out);
                return true;
            }
            pushOperand(a, out);
            pushOperand(b, out);
            out.appendFormat("    %s.%s\n", T.cString(), m.cString());
            setResult(res, true, out);
            return true;
        }
        if (op == opNeg) {
            if (res == 0 || ops.count() < (u32)1) return true;
            String* p = Wasm32.valType(res.ty());
            out.appendFormat("    %s.const 0\n", p.cString());
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    %s.sub\n", p.cString());
            setResult(res, true, out);
            return true;
        }
        if (op == opNot) {
            if (res == 0 || ops.count() < (u32)1) return true;
            String* p = Wasm32.valType(res.ty());
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    %s.const -1\n    %s.xor\n", p.cString(), p.cString());
            setResult(res, true, out);
            return true;
        }
        if (op == opPhi || op == opDbgValue)
            return true;
        return false;
    }

    bool emitShifts(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opShl || op == opLShr
         || op == opAShr) {
            if (res == 0 || ops.count() < (u32)2) return true;
            String* p = Wasm32.valType(res.ty());
            pushOperand((IROperand*)ops.get((u32)0), out);
            if (op == opLShr) {
                // Mask to the SOURCE's width first, only for signed narrow sources.
                String* st = Wasm32.tyOfOp((IROperand*)ops.get((u32)0));
                if (st != 0 && IRType.is(st, tyI8))
                    out.appendCString("    i32.const 255\n    i32.and\n");
                else if (st != 0 && IRType.is(st, tyI16))
                    out.appendCString("    i32.const 65535\n    i32.and\n");
            }
            pushOperand((IROperand*)ops.get((u32)1), out);
            widenCount((IROperand*)ops.get((u32)1), p, out);
            String* m2 = op == opShl ? String.withCString("shl")
                       : op == opLShr ? String.withCString("shr_u")
                       : String.withCString("shr_s");
            out.appendFormat("    %s.%s\n", p.cString(), m2.cString());
            setResult(res, true, out);
            return true;
        }
        if (op == opRol || op == opRor) {
            if (res == 0 || ops.count() < (u32)2) return true;
            u32 w = Wasm32.leafWidth(res.ty());
            String* p = Wasm32.valType(res.ty());
            if (w >= (u32)4 || p.equals(String.withCString("i64"))) {
                pushOperand((IROperand*)ops.get((u32)0), out);
                pushOperand((IROperand*)ops.get((u32)1), out);
                widenCount((IROperand*)ops.get((u32)1), p, out);
                out.appendFormat("    %s.%s\n", p.cString(),
                                 op == opRol ? "rotl" : "rotr");
                setResult(res, true, out);
                return true;
            }
            u32 bits = w * (u32)8;
            u32 mask = ((u32)1 << bits) - (u32)1;
            bool rol = op == opRol;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    i32.const %lu\n    i32.and\n", mask);
            pushOperand((IROperand*)ops.get((u32)1), out);
            out.appendFormat("    i32.const %lu\n    i32.rem_u\n    i32.%s\n",
                             bits, rol ? "shl" : "shr_u");
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    i32.const %lu\n    i32.and\n", mask);
            out.appendFormat("    i32.const %lu\n", bits);
            pushOperand((IROperand*)ops.get((u32)1), out);
            out.appendFormat("    i32.const %lu\n    i32.rem_u\n    i32.sub\n", bits);
            out.appendFormat("    i32.const %lu\n    i32.rem_u\n    i32.%s\n    i32.or\n",
                             bits, rol ? "shr_u" : "shl");
            setResult(res, true, out);
            return true;
        }
        return false;
    }

    bool emitCmpSel(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opICmp) {
            if (res == 0 || ops.count() < (u32)2) return true;
            String* at = Wasm32.tyOfOp((IROperand*)ops.get((u32)0));
            String* p = Wasm32.is64Ty(at) ? String.withCString("i64") : String.withCString("i32");
            String* pred = insn.pred() == 0 ? String.withCString("EQ") : insn.pred();
            bool unsignedPred = Wasm32.icmpUnsigned(pred);
            bool narrowSigned = at != 0 && (IRType.is(at, tyI8)
                                         || IRType.is(at, tyI16));
            String* mask = at != 0 && IRType.is(at, tyI8)
                ? String.withCString("    i32.const 255\n    i32.and\n")
                : String.withCString("    i32.const 65535\n    i32.and\n");
            pushOperand((IROperand*)ops.get((u32)0), out);
            if (unsignedPred && narrowSigned) out.append(mask);
            pushOperand((IROperand*)ops.get((u32)1), out);
            if (unsignedPred && narrowSigned) out.append(mask);
            out.appendFormat("    %s.%s\n", p.cString(), cmpMn(Wasm32.icmpMn(pred), pred).cString());
            setResult(res, false, out);
            return true;
        }
        if (op == opFCmp) {
            if (res == 0 || ops.count() < (u32)2) return true;
            String* at = Wasm32.tyOfOp((IROperand*)ops.get((u32)0));
            String* pred = insn.pred() == 0 ? String.withCString("OEQ") : insn.pred();
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand((IROperand*)ops.get((u32)1), out);
            out.appendFormat("    %s.%s\n",
                             (at != 0 && IRType.is(at, tyF32)) ? "f32" : "f64",
                             cmpMn(Wasm32.fcmpMn(pred), pred).cString());
            setResult(res, false, out);
            return true;
        }
        if (op == opSelect) {
            if (res == 0 || ops.count() < (u32)3) return true;
            pushOperand((IROperand*)ops.get((u32)1), out);
            pushOperand((IROperand*)ops.get((u32)2), out);
            pushCondition((IROperand*)ops.get((u32)0), out);
            out.appendCString("    select\n");
            setResult(res, false, out);
            return true;
        }
        return false;
    }

    bool emitFloat(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opFAdd || op == opFSub
         || op == opFMul || op == opFDiv) {
            if (res == 0 || ops.count() < (u32)2) return true;
            String* m3 = op == opFAdd ? String.withCString("add")
                       : op == opFSub ? String.withCString("sub")
                       : op == opFMul ? String.withCString("mul")
                       : String.withCString("div");
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand((IROperand*)ops.get((u32)1), out);
            out.appendFormat("    %s.%s\n", Wasm32.valType(res.ty()).cString(), m3.cString());
            setResult(res, false, out);
            return true;
        }
        if (op == opFNeg) {
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    %s.neg\n", Wasm32.valType(res.ty()).cString());
            setResult(res, false, out);
            return true;
        }
        if (op == opFSqrt) {
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    %s.sqrt\n", Wasm32.valType(res.ty()).cString());
            setResult(res, false, out);
            return true;
        }
        if (op == opPhi || op == opDbgValue)
            return true;
        return false;
    }

    bool emitCasts(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opZExt || op == opSExt
         || op == opTrunc) {
            if (res == 0 || ops.count() < (u32)1) return true;
            IROperand* src = (IROperand*)ops.get((u32)0);
            String* st = Wasm32.tyOfOp(src);
            pushOperand(src, out);
            bool src64 = Wasm32.is64Ty(st);
            bool dst64 = Wasm32.is64Ty(res.ty());
            if (op == opZExt && st != 0) {
                if (IRType.is(st, tyI8))
                    out.appendCString("    i32.const 255\n    i32.and\n");
                if (IRType.is(st, tyI16))
                    out.appendCString("    i32.const 65535\n    i32.and\n");
            }
            if (src64 && !dst64) out.appendCString("    i32.wrap_i64\n");
            else if (!src64 && dst64)
                out.appendCString(op == opSExt
                    ? "    i64.extend_i32_s\n" : "    i64.extend_i32_u\n");
            setResult(res, true, out);
            return true;
        }
        if (op == opFpExt) {
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    f64.promote_f32\n");
            setResult(res, false, out);
            return true;
        }
        if (op == opFpTrunc) {
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    f32.demote_f64\n");
            setResult(res, false, out);
            return true;
        }
        if (op == opSIToFp || op == opUIToFp) {
            if (res == 0 || ops.count() < (u32)1) return true;
            IROperand* src = (IROperand*)ops.get((u32)0);
            String* st = Wasm32.tyOfOp(src);
            pushOperand(src, out);
            out.appendFormat("    %s.convert_%s_%s\n",
                             Wasm32.valType(res.ty()).cString(),
                             Wasm32.is64Ty(st) ? "i64" : "i32",
                             op == opSIToFp ? "s" : "u");
            setResult(res, false, out);
            return true;
        }
        if (op == opFpToSI || op == opFpToUI) {
            if (res == 0 || ops.count() < (u32)1) return true;
            IROperand* src = (IROperand*)ops.get((u32)0);
            String* st = Wasm32.tyOfOp(src);
            pushOperand(src, out);
            out.appendFormat("    %s.trunc_sat_%s_%s\n",
                             Wasm32.is64Ty(res.ty()) ? "i64" : "i32",
                             (st != 0 && IRType.is(st, tyF32)) ? "f32" : "f64",
                             op == opFpToSI ? "s" : "u");
            // trunc_sat saturates to the 32- or 64-bit range and gives 0 for
            // NaN (spec 3.1); an 8- or 16-bit result clamps that to its own
            // range, in the result local. As the reference.
            u32 w = Wasm32.leafWidth(res.ty());
            bool sgn = op == opFpToSI;
            if (w == (u32)1 || w == (u32)2) {
                u32 v = vnum(res.pid());
                i32 hi = sgn ? (w == (u32)1 ? (i32)127 : (i32)32767) : (w == (u32)1 ? (i32)255 : (i32)65535);
                out.appendFormat("    local.set $v%lu\n", v);
                out.appendFormat("    i32.const %ld\n    local.get $v%lu\n    local.get $v%lu\n    i32.const %ld\n    i32.%s\n    select\n    local.set $v%lu\n",
                                 hi, v, v, hi, sgn ? "gt_s" : "gt_u", v);
                if (sgn) {
                    i32 lo = w == (u32)1 ? (i32)-128 : (i32)-32768;
                    out.appendFormat("    i32.const %ld\n    local.get $v%lu\n    local.get $v%lu\n    i32.const %ld\n    i32.lt_s\n    select\n    local.set $v%lu\n",
                                     lo, v, v, lo, v);
                }
                return true;
            }
            setResult(res, true, out);
            return true;
        }
        return false;
    }

    // A scalar load of `t` from the address on the stack.
    void emitScalarLoad(String* t, String* out)
    {
        u32 w = Wasm32.leafWidth(t);
        if (w == (u32)0) w = (u32)4;
        bool sgn = Wasm32.isSignedTy(t);
        String* p = Wasm32.valType(t);
        if (p.equals(String.withCString("i32")) || p.equals(String.withCString("i64"))) {
            if (w == (u32)1)
                out.appendFormat("    %s.load8_%s\n", p.cString(), sgn ? "s" : "u");
            else if (w == (u32)2)
                out.appendFormat("    %s.load16_%s\n", p.cString(), sgn ? "s" : "u");
            else if (w == (u32)4 && p.equals(String.withCString("i64")))
                out.appendFormat("    i64.load32_%s\n", sgn ? "s" : "u");
            else
                out.appendFormat("    %s.load\n", p.cString());
        } else {
            out.appendFormat("    %s.load\n", p.cString());
        }
    }

    // A scalar store of `t` (address, value already on the stack).
    void emitScalarStore(String* t, String* out)
    {
        u32 w = t == 0 ? (u32)4 : Wasm32.leafWidth(t);
        if (w == (u32)0) w = (u32)4;
        String* p = Wasm32.valType(t);
        if (p.equals(String.withCString("i32")) || p.equals(String.withCString("i64"))) {
            if (w == (u32)1) out.appendFormat("    %s.store8\n", p.cString());
            else if (w == (u32)2) out.appendFormat("    %s.store16\n", p.cString());
            else if (w == (u32)4 && p.equals(String.withCString("i64")))
                out.appendCString("    i64.store32\n");
            else out.appendFormat("    %s.store\n", p.cString());
        } else {
            out.appendFormat("    %s.store\n", p.cString());
        }
    }

    bool emitMemoryOps(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opLoad || op == opLoadVolatile) {
            if (res == 0 || ops.count() < (u32)1) return true;
            String* rt = res.ty();
            if (Wasm32.isAggTy(rt)) {
                out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
                pushOperand((IROperand*)ops.get((u32)0), out);
                out.appendFormat("    i32.const %lu\n    memory.copy\n",
                                 aggSize(layoutOf(rt)));
                return true;
            }
            pushOperand((IROperand*)ops.get((u32)0), out);
            emitScalarLoad(rt, out);
            setResult(res, false, out);
            return true;
        }
        if (op == opStore || op == opStoreVolatile) {
            if (ops.count() < (u32)2) return true;
            IROperand* vop = (IROperand*)ops.get((u32)1);
            String* vt = Wasm32.tyOfOp(vop);
            if (vt != 0 && Wasm32.isAggTy(vt)) {
                pushOperand((IROperand*)ops.get((u32)0), out);
                pushOperand(vop, out);
                out.appendFormat("    i32.const %lu\n    memory.copy\n",
                                 aggSize(layoutOf(vt)));
                return true;
            }
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand(vop, out);
            emitScalarStore(vt, out);
            return true;
        }
        if (op == opMemCopy || op == opMemSet) {
            if (ops.count() < (u32)3) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand((IROperand*)ops.get((u32)1), out);
            pushOperand((IROperand*)ops.get((u32)2), out);
            out.appendCString(op == opMemCopy
                ? "    memory.copy\n" : "    memory.fill\n");
            return true;
        }
        if (op == opAddrOf) {
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            setResult(res, false, out);
            return true;
        }
        if (op == opFieldAddr) {
            if (res == 0 || ops.count() < (u32)2) return true;
            IROperand* base = (IROperand*)ops.get((u32)0);
            String* bt = Wasm32.tyOfOp(base);
            IRLayout* lay = layoutOf(Wasm32.pointeeOf(bt));
            u32 off = fieldOffset(lay, (u32)((IROperand*)ops.get((u32)1)).imm());
            pushOperand(base, out);
            if (off != (u32)0)
                out.appendFormat("    i32.const %lu\n    i32.add\n", off);
            setResult(res, false, out);
            return true;
        }
        if (op == opElementAddr) {
            if (res == 0 || ops.count() < (u32)2) return true;
            IROperand* base = (IROperand*)ops.get((u32)0);
            String* bt = Wasm32.tyOfOp(base);
            String* pointee = Wasm32.pointeeOf(bt);
            u32 es = (u32)1;
            if (pointee != (String*)0) {
                es = fieldWidth(pointee);
                if (es == (u32)0) es = (u32)1;
            }
            pushOperand(base, out);
            IROperand* idx = (IROperand*)ops.get((u32)1);
            pushOperand(idx, out);
            if (Wasm32.is64Ty(Wasm32.tyOfOp(idx))) out.appendCString("    i32.wrap_i64\n");
            if (es != (u32)1)
                out.appendFormat("    i32.const %lu\n    i32.mul\n", es);
            out.appendCString("    i32.add\n");
            setResult(res, false, out);
            return true;
        }
        return false;
    }

    bool emitAggOps(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opAggBuild) {
            if (res == 0) return true;
            IRLayout* lay = layoutOf(res.ty());
            if (lay == (IRLayout*)0) return true;
            u32 nf = lay.fieldCount();
            for (u32 i = (u32)0; i < nf && i < ops.count(); i = i + (u32)1) {
                String* ft = lay.typeAt(i);
                u32 off = lay.offsetAt(i);
                if (Wasm32.memOrVoid(ft)) continue;
                out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
                if (Wasm32.isAggTy(ft)) {
                    if (off != (u32)0)
                        out.appendFormat("    i32.const %lu\n    i32.add\n", off);
                    pushOperand((IROperand*)ops.get(i), out);
                    out.appendFormat("    i32.const %lu\n    memory.copy\n",
                                     aggSize(layoutOf(ft)));
                    continue;
                }
                if (off != (u32)0)
                    out.appendFormat("    i32.const %lu\n    i32.add\n", off);
                pushOperand((IROperand*)ops.get(i), out);
                emitScalarStore(ft, out);
            }
            return true;
        }
        if (op == opAggExtract) {
            if (res == 0 || ops.count() < (u32)2) return true;
            IROperand* agg = (IROperand*)ops.get((u32)0);
            String* at = Wasm32.tyOfOp(agg);
            IRLayout* lay = layoutOf(at);
            u32 idx = (u32)((IROperand*)ops.get((u32)1)).imm();
            u32 off = fieldOffset(lay, idx);
            String* ft = (lay != 0 && idx < lay.fieldCount()) ? lay.typeAt(idx) : (String*)0;
            if (ft != 0 && Wasm32.isAggTy(ft)) {
                out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
                pushOperand(agg, out);
                if (off != (u32)0)
                    out.appendFormat("    i32.const %lu\n    i32.add\n", off);
                out.appendFormat("    i32.const %lu\n    memory.copy\n",
                                 aggSize(layoutOf(ft)));
                return true;
            }
            pushOperand(agg, out);
            if (off != (u32)0)
                out.appendFormat("    i32.const %lu\n    i32.add\n", off);
            emitScalarLoad(ft, out);
            setResult(res, false, out);
            return true;
        }
        return false;
    }

    // The wasm parameters a C function's declared signature takes (an
    // aggregate result's sret pointer counted).
    u32 wasmParamCount(IRSymbol* sym)
    {
        String* sig = signatureFromShellSig(sym.signature());
        u32 n = (u32)0;
        String* key = String.withCString("(param ");
        u32 at = sig.byteIndexOf(key);
        while (at != String.notFound()) {
            n = n + (u32)1;
            sig = sig.substringFromByte(at + key.byteLength());
            at = sig.byteIndexOf(key);
        }
        return n;
    }

    // A call to a C variadic function, as clang's wasm32 convention has it
    // (#1092): the declared parameters as usual, then one i32 more, the
    // address of the variadic arguments, stored in order in a block on the
    // shadow stack, each on its own size (a double and an i64 on 8, the
    // rest, promoted to int, on 4). The block is taken for the call alone.
    bool emitVariadicCall(IRInsn* insn, IRSymbol* sym, Array* ops, bool sretCall, String* out)
    {
        IRValue* res = insn.res();
        u32 fixed = wasmParamCount(sym) - (sretCall ? (u32)1 : (u32)0);
        if (fixed + (u32)1 > ops.count()) fixed = ops.count() - (u32)1;
        Array* offs = new Array();
        Array* kinds = new Array();
        u32 size = (u32)0;
        for (u32 i = (u32)1 + fixed; i < ops.count(); i = i + (u32)1) {
            String* t = Wasm32.tyOfOp((IROperand*)ops.get(i));
            if (t == 0) t = String.withCString("I32");
            if (Wasm32.isAggTy(t)) {
                Stdio.printf("xcc-cg-wasm32: error: a structure passed to the C variadic function '%s' is not built yet (#1092)\n",
                             sym.name().cString());
                _fatalImport = true;
                return true;
            }
            String* vt = Wasm32.valType(t);
            u32 w = (vt.equals(String.withCString("i64")) || vt.equals(String.withCString("f64"))) ? (u32)8 : (u32)4;
            size = Wasm32.alignUp(size, w);
            offs.add((Object*)Number.with(size));
            kinds.add((Object*)vt);
            size = size + w;
        }
        u32 block = Wasm32.alignUp(size, (u32)16);
        if (block > (u32)0) {
            out.appendFormat("    global.get $__sp\n    i32.const %lu\n    i32.sub\n    global.set $__sp\n", block);
            for (u32 k = (u32)0; k < offs.count(); k = k + (u32)1) {
                out.appendCString("    global.get $__sp\n");
                pushOperand((IROperand*)ops.get((u32)1 + fixed + k), out);
                out.appendFormat("    %s.store offset=%lu\n", ((String*)kinds.get(k)).cString(),
                                 ((Number*)offs.get(k)).asU32());
            }
        }
        if (sretCall) out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
        for (u32 i = (u32)1; i <= fixed; i = i + (u32)1)
            pushOperand((IROperand*)ops.get(i), out);
        out.appendCString("    global.get $__sp\n");
        out.appendFormat("    call $%s\n", sym.name().cString());
        if (block > (u32)0)
            out.appendFormat("    global.get $__sp\n    i32.const %lu\n    i32.add\n    global.set $__sp\n", block);
        if (res != 0 && !sretCall && !Wasm32.memOrVoid(res.ty()))
            setResult(res, false, out);
        else if (!sretCall && returnsValue(sym))
            out.appendCString("    drop\n");
        return true;
    }

    // Whether a call to `sym` leaves a value on the stack: its declared
    // signature returns one. A call whose result the IR does not take (C's
    // memcpy from LLVM's void llvm.memcpy, once the unused result is gone)
    // must drop it, or the block it is in ends with a value too many.
    bool returnsValue(IRSymbol* sym)
    {
        if (sym == 0 || sym.signature() == (String*)0) return false;
        return signatureFromShellSig(sym.signature()).contains(String.withCString("(result"));
    }

    bool emitCalls(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        if (op == opCall || op == opCallCloaked
         || op == opCallBanked) {
            if (ops.count() < (u32)1
                || ((IROperand*)ops.get((u32)0)).kind() != (u8)OPK_SYM) {
                if (res != 0) {
                    out.appendCString("    i32.const 0\n");
                    setResult(res, false, out);
                }
                return true;
            }
            IROperand* callee = (IROperand*)ops.get((u32)0);
            bool sretCall = res != 0 && Wasm32.isAggTy(res.ty());
            IRSymbol* csym = symbolNamed(callee.name());
            if (csym != 0 && csym.variadic() && csym.cabi())
                return emitVariadicCall(insn, csym, ops, sretCall, out);
            if (sretCall) out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
            for (u32 i = (u32)1; i < ops.count(); i = i + (u32)1)
                pushOperand((IROperand*)ops.get(i), out);
            out.appendFormat("    call $%s\n", callee.name().cString());
            if (res != 0 && !sretCall && !Wasm32.memOrVoid(res.ty()))
                setResult(res, false, out);
            else if (!sretCall && returnsValue(csym))
                out.appendCString("    drop\n");
            return true;
        }
        if (op == opCallIndirect
         || op == opCallBankedIndirect) {
            if (ops.count() < (u32)1) return true;
            bool sretCall = res != 0 && Wasm32.isAggTy(res.ty());
            if (sretCall) out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
            Array* argTys = new Array();
            for (u32 i = (u32)1; i < ops.count(); i = i + (u32)1) {
                IROperand* a = (IROperand*)ops.get(i);
                String* t = Wasm32.tyOfOp(a);
                argTys.add((Object*)(t == 0 ? String.withCString("I32") : t));
                pushOperand(a, out);
            }
            pushOperand((IROperand*)ops.get((u32)0), out);
            String* ty = indirectTypeFor(argTys, res == 0 ? (String*)0 : res.ty()); // Agg → the leading sret param this call pushed (bug 606)
            out.appendFormat("    call_indirect (type $%s)\n", ty.cString());
            if (res != 0 && !sretCall && !Wasm32.memOrVoid(res.ty()))
                setResult(res, false, out);
            return true;
        }
        if (op == opVTblDispatch) {
            if (ops.count() < (u32)2) return true;
            bool sretCall = res != 0 && Wasm32.isAggTy(res.ty());
            if (sretCall) out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
            Array* argTys = new Array();
            IROperand* recv = (IROperand*)ops.get((u32)0);
            String* rt = Wasm32.tyOfOp(recv);
            argTys.add((Object*)(rt == 0 ? String.withCString("I32") : rt));
            pushOperand(recv, out);
            for (u32 i = (u32)2; i < ops.count(); i = i + (u32)1) {
                IROperand* a = (IROperand*)ops.get(i);
                String* t = Wasm32.tyOfOp(a);
                argTys.add((Object*)(t == 0 ? String.withCString("I32") : t));
                pushOperand(a, out);
            }
            pushOperand(recv, out);
            out.appendCString("    i32.load\n");
            i64 slot = ((IROperand*)ops.get((u32)1)).imm();
            if (slot != (i64)0)
                out.appendFormat("    i32.const %s\n    i32.add\n",
                                 String.withI64(slot * (i64)4).cString());
            out.appendCString("    i32.load\n");
            String* ty = indirectTypeFor(argTys, res == 0 ? (String*)0 : res.ty()); // Agg → the leading sret param this call pushed (bug 606)
            out.appendFormat("    call_indirect (type $%s)\n", ty.cString());
            if (res != 0 && !sretCall && !Wasm32.memOrVoid(res.ty()))
                setResult(res, false, out);
            return true;
        }
        if (op == opVTblLoad) {
            if (res == 0 || ops.count() < (u32)2) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendFormat("    local.set $v%lu\n", vnum(res.pid()));
            out.appendFormat("    local.get $v%lu\n    if\n", vnum(res.pid()));
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    i32.load\n");
            i64 slot = ((IROperand*)ops.get((u32)1)).imm();
            if (slot != (i64)0)
                out.appendFormat("    i32.const %s\n    i32.add\n",
                                 String.withI64(slot * (i64)4).cString());
            out.appendFormat("    i32.load\n    local.set $v%lu\n    else\n", vnum(res.pid()));
            out.appendFormat("    i32.const 0\n    local.set $v%lu\n    end\n", vnum(res.pid()));
            return true;
        }
        return false;
    }

    // With the receiver on the stack, push the protocol id and the method
    // index from a ProtoDispatch/ProtoLoad and look the table index up.
    void emitItabLookup(Array* ops, String* out)
    {
        out.appendFormat("    i32.const %ld\n", (i32)((IROperand*)ops.get((u32)1)).imm());
        out.appendFormat("    i32.const %ld\n", (i32)((IROperand*)ops.get((u32)2)).imm());
        out.appendCString("    call $__xtc_itab\n");
    }

    // The itable walk, one private copy per module that dispatches through
    // a protocol. Vtable word 1 is the itable: (protoId, &table) pairs ending
    // in a zero id, each table the protocol's methods in declaration order.
    // Both follow from the protocol alone, so a library and its client agree
    // on them without agreeing on vtable slot numbers (bug 266).
    void emitItabHelper(String* out)
    {
        out.appendCString(
        "  (func $__xtc_itab (param $o i32) (param $pid i32) (param $idx i32) (result i32)\n"
        "    (local $t i32)\n"
        "    local.get $o\n    i32.eqz\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    local.get $o\n    i32.load\n    i32.load offset=4\n    local.tee $t\n    i32.eqz\n"
        "    if\n      i32.const 0\n      return\n    end\n"
        "    block $miss\n    loop $walk\n"
        "    local.get $t\n    i32.load\n    local.get $pid\n    i32.eq\n"
        "    if\n"
        "      local.get $t\n      i32.load offset=4\n"
        "      local.get $idx\n      i32.const 2\n      i32.shl\n      i32.add\n"
        "      i32.load\n      return\n"
        "    end\n"
        "    local.get $t\n    i32.load\n    i32.eqz\n    br_if $miss\n"
        "    local.get $t\n    i32.const 8\n    i32.add\n    local.set $t\n"
        "    br $walk\n    end\n    end\n"
        "    i32.const 0\n  )\n");
    }

    bool emitArc(IRInsn* insn, u16 op, String* out)
    {
        IRValue* res = insn.res();
        Array* ops = Wasm32.dataOps(insn);

        // [recv, protoId, index, args…]: the callee's table index comes from
        // the receiver's itable ($__xtc_itab, emitted into this module), and
        // the call is the VTblDispatch call_indirect. A class that does not
        // answer to the protocol gives index 0, which traps.
        if (op == opProtoDispatch) {
            if (ops.count() < (u32)3) return true;
            bool sretCall = res != 0 && Wasm32.isAggTy(res.ty());
            if (sretCall) out.appendFormat("    local.get $v%lu\n", vnum(res.pid()));
            Array* argTys = new Array();
            IROperand* recv = (IROperand*)ops.get((u32)0);
            String* rt = Wasm32.tyOfOp(recv);
            argTys.add((Object*)(rt == 0 ? String.withCString("I32") : rt));
            pushOperand(recv, out);
            for (u32 i = (u32)3; i < ops.count(); i = i + (u32)1) {
                IROperand* a = (IROperand*)ops.get(i);
                String* t = Wasm32.tyOfOp(a);
                argTys.add((Object*)(t == 0 ? String.withCString("I32") : t));
                pushOperand(a, out);
            }
            pushOperand(recv, out);
            emitItabLookup(ops, out);
            String* ty = indirectTypeFor(argTys, res == 0 ? (String*)0 : res.ty()); // Agg → the leading sret param this call pushed (bug 606)
            out.appendFormat("    call_indirect (type $%s)\n", ty.cString());
            if (res != 0 && !sretCall && !Wasm32.memOrVoid(res.ty()))
                setResult(res, false, out);
            return true;
        }
        // [recv, protoId, index]: the table index alone, 0 for a null
        // receiver or an unimplemented `optional` (the respondsTo test).
        if (op == opProtoLoad) {
            if (res == 0 || ops.count() < (u32)3) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            emitItabLookup(ops, out);
            setResult(res, false, out);
            return true;
        }
        if (op == opRetain) {
            if (ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    call $__xtc_retain\n");
            return true;
        }
        if (op == opRelease || op == opAutorelease) {
            if (ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    call $__xtc_release\n");
            return true;
        }
        if (op == opWeakRegister) {
            if (ops.count() < (u32)2) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            pushOperand((IROperand*)ops.get((u32)1), out);
            out.appendCString("    call $_xtc_weak_register\n");
            return true;
        }
        if (op == opWeakUnregister) {
            if (ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    call $_xtc_weak_unregister\n");
            return true;
        }
        if (op == opWeakLoad) {
            if (res == 0 || ops.count() < (u32)1) return true;
            pushOperand((IROperand*)ops.get((u32)0), out);
            out.appendCString("    i32.load\n");
            setResult(res, false, out);
            return true;
        }
        if (op == opClassDowncast
         || op == opClassDowncastFailable) {
            if (res != 0 && ops.count() >= (u32)1) {
                pushOperand((IROperand*)ops.get((u32)0), out);
                setResult(res, false, out);
            }
            return true;
        }
        if (op == opAsm) {
            // No wasm lowering for inline asm, and this is FATAL — the module
            // written without it is missing the asm's effect and is refused
            // at load. Mirrors the reference; reported through the flag the
            // drivers already refuse on (bug 131's residue).
            Stdio.error(String.withCString("xcc-cg-wasm32: error: inline asm has no wasm lowering (guard the source with #if ARCH_wasm32)\n"));
            _fatalImport = true;
            return true;
        }
        if (op == opBankSave
         || op == opBankRestore
         || op == opBankSelectFor)
            return true;
        return false;
    }

    // ── Phi edges and terminators ────────────────────────────────────────
    // Parallel copies: push every source, local.set every destination in
    // REVERSE — the operand-stack snapshot is the parallel read (#683).
    void emitPhiCopies(IRBlock* pred, IRBlock* succ, String* out)
    {
        Array* dsts = new Array();
        for (u32 p = (u32)0; p < succ.phis().count(); p = p + (u32)1) {
            IRInsn* phi = (IRInsn*)succ.phis().get(p);
            if (phi.res() == 0 || Wasm32.memOrVoid(phi.res().ty())) continue;
            for (u32 i = (u32)0; i + (u32)1 < phi.ops().count(); i = i + (u32)2) {
                IROperand* b = (IROperand*)phi.ops().get(i);
                if (b.kind() != (u8)OPK_BLOCK) continue;
                if (b.blk() != pred) continue;
                pushOperand((IROperand*)phi.ops().get(i + (u32)1), out);
                dsts.add((Object*)phi.res());
                break;
            }
        }
        for (u32 i = dsts.count(); i > (u32)0; i = i - (u32)1)
            out.appendFormat("    local.set $v%lu\n",
                             vnum(((IRValue*)dsts.get(i - (u32)1)).pid()));
    }

    void emitFramePop(WasmFnCtx* ctx, String* out)
    {
        if (ctx._frameSize == (u32)0) return;
        // A function holding a secret, or a `:constantTime` one, zeroes its
        // shadow frame before popping it (#1605). As the reference.
        if (ctx._fn.constantTime() || ctx._fn.scrubFrame())
            out.appendFormat("    local.get $fp\n    i32.const 0\n    i32.const %lu\n    memory.fill\n",
                             ctx._frameSize);
        out.appendFormat("    local.get $fp\n    i32.const %lu\n    i32.add\n",
                         ctx._frameSize);
        out.appendCString("    global.set $__sp\n");
    }

    u32 blockIndexOf(IRFunc* fn, IRBlock* b)
    {
        for (u32 i = (u32)0; i < fn.blocks().count(); i = i + (u32)1)
            if ((IRBlock*)fn.blocks().get(i) == b) return i;
        return (u32)0;
    }

    // A block whose LAST instruction is a call whose result the terminator
    // immediately Returns fuses into `return_call` — same constraints as the
    // reference: no frame, no sret, matching valtypes (or both void), direct
    // Call or CallIndirect only.
    IRInsn* tailCallableInsn(IRBlock* b, IRFunc* fn, WasmFnCtx* ctx)
    {
        if (!_tailCalls || ctx._frameSize != (u32)0 || ctx._hasSret) return (IRInsn*)0;
        IRInsn* term = b.term();
        if (term == (IRInsn*)0 || !term.isOp(opReturn))
            return (IRInsn*)0;
        if (b.insns().count() == (u32)0) return (IRInsn*)0;
        IRInsn* last = (IRInsn*)b.insns().get(b.insns().count() - (u32)1);
        bool isCall = last.isOp(opCall);
        bool isInd  = last.isOp(opCallIndirect);
        if (!isCall && !isInd) return (IRInsn*)0;
        Array* dops = Wasm32.dataOps(last);
        if (isCall && (dops.count() < (u32)1
            || ((IROperand*)dops.get((u32)0)).kind() != (u8)OPK_SYM))
            return (IRInsn*)0;
        IRValue* res = last.res();
        bool callVoid = res == (IRValue*)0 || Wasm32.memOrVoid(res.ty());
        bool fnVoid = fn.ret() == (String*)0 || Wasm32.memOrVoid(fn.ret());
        if (callVoid != fnVoid) return (IRInsn*)0;
        if (fnVoid) return last;
        if (Wasm32.isAggTy(res.ty()) || Wasm32.isAggTy(fn.ret())) return (IRInsn*)0;
        Array* tops = Wasm32.dataOps(term);
        if (tops.count() < (u32)1) return (IRInsn*)0;
        IROperand* val = (IROperand*)tops.get((u32)0);
        if (val.kind() != (u8)OPK_USE || val.val() == (IRValue*)0
            || val.val().pid() != res.pid())
            return (IRInsn*)0;
        if (!Wasm32.valType(res.ty()).equals(Wasm32.valType(fn.ret())))
            return (IRInsn*)0;
        return last;
    }

    void emitTailCall(IRInsn* call, IRFunc* fn, WasmFnCtx* ctx, String* out)
    {
        Array* ops = Wasm32.dataOps(call);
        if (call.isOp(opCall)) {
            IROperand* callee = (IROperand*)ops.get((u32)0);
            for (u32 i = (u32)1; i < ops.count(); i = i + (u32)1)
                pushOperand((IROperand*)ops.get(i), out);
            out.appendFormat("    return_call $%s\n", callee.name().cString());
            return;
        }
        Array* argTys = new Array();
        for (u32 i = (u32)1; i < ops.count(); i = i + (u32)1) {
            IROperand* a = (IROperand*)ops.get(i);
            String* t = Wasm32.tyOfOp(a);
            argTys.add((Object*)(t == 0 ? String.withCString("I32") : t));
            pushOperand(a, out);
        }
        pushOperand((IROperand*)ops.get((u32)0), out);
        IRValue* res = call.res();
        String* rt = (res != (IRValue*)0 && !Wasm32.memOrVoid(res.ty()))
                   ? res.ty() : (String*)0;
        String* ty = indirectTypeFor(argTys, rt);
        out.appendFormat("    return_call_indirect (type $%s)\n", ty.cString());
    }

    void emitTerminator(IRInsn* term, IRBlock* b, IRFunc* fn, WasmFnCtx* ctx, String* out)
    {
        if (term == 0) { out.appendCString("    unreachable\n"); return; }
        u16 op = term.opc();
        Array* ops = Wasm32.dataOps(term);

        if (op == opBranch) {
            IRBlock* target = ops.count() > (u32)0
                ? ((IROperand*)ops.get((u32)0)).blk() : (IRBlock*)0;
            emitPhiCopies(b, target, out);
            out.appendFormat("    i32.const %lu\n    local.set $pc\n    br $dispatch\n",
                             blockIndexOf(fn, target));
            return;
        }
        if (op == opCondBranch) {
            IRBlock* thenB = ops.count() > (u32)1
                ? ((IROperand*)ops.get((u32)1)).blk() : (IRBlock*)0;
            IRBlock* elseB = ops.count() > (u32)2
                ? ((IROperand*)ops.get((u32)2)).blk() : (IRBlock*)0;
            pushCondition((IROperand*)ops.get((u32)0), out);
            out.appendCString("    if\n");
            emitPhiCopies(b, thenB, out);
            out.appendFormat("    i32.const %lu\n    local.set $pc\n    else\n",
                             blockIndexOf(fn, thenB));
            emitPhiCopies(b, elseB, out);
            out.appendFormat("    i32.const %lu\n    local.set $pc\n    end\n",
                             blockIndexOf(fn, elseB));
            out.appendCString("    br $dispatch\n");
            return;
        }
        if (op == opReturn) {
            IROperand* val = ops.count() > (u32)0 ? (IROperand*)ops.get((u32)0) : (IROperand*)0;
            if (ctx._hasSret && val != 0) {
                out.appendCString("    local.get $sret\n");
                pushOperand(val, out);
                String* vt = Wasm32.tyOfOp(val);
                out.appendFormat("    i32.const %lu\n    memory.copy\n",
                                 aggSize(layoutOf(vt)));
                emitFramePop(ctx, out);
                out.appendCString("    return\n");
                return;
            }
            bool scalarRet = !Wasm32.memOrVoid(fn.ret()) && !Wasm32.isAggTy(fn.ret());
            if (scalarRet && val != 0) {
                emitFramePop(ctx, out);
                pushOperand(val, out);
                out.appendCString("    return\n");
            } else {
                emitFramePop(ctx, out);
                if (scalarRet)
                    out.appendFormat("    %s.const 0\n    return\n",
                                     Wasm32.valType(fn.ret()).cString());
                else
                    out.appendCString("    return\n");
            }
            return;
        }
        if (op == opUnreachable) {
            out.appendCString("    unreachable\n");
            return;
        }
        out.appendCString("    unreachable\n");
    }

    // ── Structured control flow (-O1+) ───────────────────────────────────
    // The dominator-tree relooper, twin of the original's structured mode:
    // reverse postorder by DFS (successors in terminator-operand order),
    // iterative-RPO immediate dominators, back edges → `loop`, merge nodes
    // → `block` ends, everything else inlined at its single forward branch.
    // An irreducible CFG (or an unknown terminator) returns null and the
    // function keeps the dispatch loop.

    void structureDFS(u32 u, WasmCFGPlan* plan, bool* visited, Array* post)
    {
        visited[u] = true;
        Array* s = (Array*)plan._succs.get(u);
        for (u32 i = (u32)0; i < s.count(); i = i + (u32)1) {
            u32 v = ((Number*)s.get(i)).asU32();
            if (!visited[v]) structureDFS(v, plan, visited, post);
        }
        post.add((Object*)Number.with(u));
    }

    // Does a dominate b?  (b's idom chain; the entry's idom is itself.)
    static bool wasmDominates(i32* idom, u32 a, u32 b)
    {
        while (true) {
            if (a == b) return true;
            i32 up = idom[b];
            if (up < (i32)0 || (u32)up == b) return false;
            b = (u32)up;
        }
        return false;
    }

    WasmCFGPlan* structurePlan(IRFunc* fn)
    {
        u32 n = fn.blocks().count();
        if (n == (u32)0) return (WasmCFGPlan*)0;
        WasmCFGPlan* plan = new WasmCFGPlan();
        plan.sizeTo(n);

        // Successor lists (edge-per-operand: a CondBranch with both arms on
        // one block contributes TWO edges — that is what makes it a merge
        // node below).
        for (u32 i = (u32)0; i < n; i = i + (u32)1) {
            IRBlock* b = (IRBlock*)fn.blocks().get(i);
            IRInsn* term = b.term();
            Array* s = new Array();
            if (term != 0) {
                u16 op = term.opc();
                bool isBr = op == opBranch;
                bool isCond = op == opCondBranch;
                if (isBr || isCond) {
                    for (u32 k = (u32)0; k < term.ops().count(); k = k + (u32)1) {
                        IROperand* o = (IROperand*)term.ops().get(k);
                        if (o.kind() != (u8)OPK_BLOCK) continue;
                        s.add((Object*)Number.with(blockIndexOf(fn, o.blk())));
                    }
                    if (isBr && s.count() != (u32)1) { plan.dropSlots(); return (WasmCFGPlan*)0; }
                    if (isCond && s.count() != (u32)2) { plan.dropSlots(); return (WasmCFGPlan*)0; }
                } else if (op == opReturn
                        || op == opUnreachable) {
                } else {
                    plan.dropSlots();
                    return (WasmCFGPlan*)0;
                }
            }
            plan._succs.add((Object*)s);
        }

        // Reverse postorder from the entry (block 0). Unreachable blocks
        // keep rpoIndex -1 and are never emitted in structured mode.
        bool* visited = new bool[n];
        for (u32 i = (u32)0; i < n; i = i + (u32)1) visited[i] = false;
        Array* post = new Array();
        structureDFS((u32)0, plan, visited, post);
        delete visited;
        Array* rpo = new Array();     // rpo position -> Number@ block
        for (u32 i = post.count(); i > (u32)0; i = i - (u32)1) {
            u32 b = ((Number*)post.get(i - (u32)1)).asU32();
            plan._rpoIndex[b] = (i32)rpo.count();
            rpo.add((Object*)Number.with(b));
        }

        // Predecessor EDGE lists (reachable sources only), in block order.
        Array* preds = new Array();   // per block: Array@ of Number@
        for (u32 i = (u32)0; i < n; i = i + (u32)1) preds.add((Object*)new Array());
        for (u32 u = (u32)0; u < n; u = u + (u32)1) {
            if (plan._rpoIndex[u] < (i32)0) continue;
            Array* s = (Array*)plan._succs.get(u);
            for (u32 k = (u32)0; k < s.count(); k = k + (u32)1)
                ((Array*)preds.get(((Number*)s.get(k)).asU32()))
                    .add((Object*)Number.with(u));
        }

        // Immediate dominators — the iterative RPO algorithm, intersect
        // walking idom chains by RPO position.
        plan._idom[0] = (i32)0;
        bool changed = true;
        while (changed) {
            changed = false;
            for (u32 i = (u32)1; i < rpo.count(); i = i + (u32)1) {
                u32 b = ((Number*)rpo.get(i)).asU32();
                i32 newIdom = (i32)-1;
                Array* pl = (Array*)preds.get(b);
                for (u32 k = (u32)0; k < pl.count(); k = k + (u32)1) {
                    u32 p = ((Number*)pl.get(k)).asU32();
                    if (plan._idom[p] < (i32)0) continue;   // not yet reached
                    if (newIdom < (i32)0) { newIdom = (i32)p; continue; }
                    u32 a = p;
                    u32 c = (u32)newIdom;
                    while (a != c) {
                        while (plan._rpoIndex[a] > plan._rpoIndex[c])
                            a = (u32)plan._idom[a];
                        while (plan._rpoIndex[c] > plan._rpoIndex[a])
                            c = (u32)plan._idom[c];
                    }
                    newIdom = (i32)a;
                }
                if (plan._idom[b] != newIdom) { plan._idom[b] = newIdom; changed = true; }
            }
        }

        // Retreating edges: natural back edges mark loop headers; one whose
        // target does not dominate its source makes the CFG irreducible.
        for (u32 u = (u32)0; u < n; u = u + (u32)1) {
            if (plan._rpoIndex[u] < (i32)0) continue;
            Array* s = (Array*)plan._succs.get(u);
            for (u32 k = (u32)0; k < s.count(); k = k + (u32)1) {
                u32 v = ((Number*)s.get(k)).asU32();
                if (plan._rpoIndex[v] > plan._rpoIndex[u]) continue;
                if (!Wasm32.wasmDominates(plan._idom, v, u)) {
                    plan.dropSlots();
                    return (WasmCFGPlan*)0;    // irreducible
                }
                plan._loopHeader[v] = true;
            }
        }

        // Merge nodes: two or more forward in-edges.
        for (u32 v = (u32)0; v < n; v = v + (u32)1) {
            u32 fwd = (u32)0;
            if (plan._rpoIndex[v] >= (i32)0) {
                Array* pl = (Array*)preds.get(v);
                for (u32 k = (u32)0; k < pl.count(); k = k + (u32)1)
                    if (plan._rpoIndex[((Number*)pl.get(k)).asU32()]
                            < plan._rpoIndex[v]) fwd = fwd + (u32)1;
            }
            plan._mergeNode[v] = fwd >= (u32)2;
        }

        // Each block's dominator-tree children that are merge nodes, in
        // RPO order.
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            plan._mergeKids.add((Object*)new Array());
        for (u32 i = (u32)1; i < rpo.count(); i = i + (u32)1) {
            u32 b = ((Number*)rpo.get(i)).asU32();
            if (!plan._mergeNode[b]) continue;
            ((Array*)plan._mergeKids.get((u32)plan._idom[b]))
                .add((Object*)Number.with(b));
        }
        return plan;
    }

    // One structured edge: phi copies (the same parallel-copy scheme as the
    // dispatch form), then a `br` up to the loop header (back edge), a `br`
    // out to the block that ends where a merge node begins (forward edge),
    // or the target inlined in place (its single forward entry IS this edge).
    void emitStructuredBranchTo(u32 v, u32 u, WasmCFGPlan* plan, IRFunc* fn,
                                WasmFnCtx* ctx, String* out)
    {
        emitPhiCopies((IRBlock*)fn.blocks().get(u), (IRBlock*)fn.blocks().get(v), out);
        if (plan._rpoIndex[v] <= plan._rpoIndex[u])
            out.appendFormat("    br $L%lu\n", v);
        else if (plan._mergeNode[v])
            out.appendFormat("    br $B%lu\n", v);
        else
            emitStructuredTree(v, plan, fn, ctx, out);
    }

    void emitStructuredTerminator(IRInsn* term, u32 u, WasmCFGPlan* plan,
                                  IRFunc* fn, WasmFnCtx* ctx, String* out)
    {
        if (term != 0 && term.isOp(opBranch)) {
            Array* ops = Wasm32.dataOps(term);
            u32 t = blockIndexOf(fn, ((IROperand*)ops.get((u32)0)).blk());
            emitStructuredBranchTo(t, u, plan, fn, ctx, out);
            return;
        }
        if (term != 0 && term.isOp(opCondBranch)) {
            Array* ops = Wasm32.dataOps(term);
            u32 ti = blockIndexOf(fn, ((IROperand*)ops.get((u32)1)).blk());
            u32 ei = blockIndexOf(fn, ((IROperand*)ops.get((u32)2)).blk());
            pushCondition((IROperand*)ops.get((u32)0), out);
            out.appendCString("    if\n");
            emitStructuredBranchTo(ti, u, plan, fn, ctx, out);
            out.appendCString("    else\n");
            emitStructuredBranchTo(ei, u, plan, fn, ctx, out);
            out.appendCString("    end\n");
            return;
        }
        // Return / Unreachable / none — the shared path (no $pc involved).
        emitTerminator(term, (IRBlock*)fn.blocks().get(u), fn, ctx, out);
    }

    // The dominator-tree translation: emit X wrapped in `loop $L<X>` when it
    // heads one, with one `block $B<kid>` per merge-node dominator child —
    // opened outermost for the HIGHEST-RPO child, so each block's `end` sits
    // exactly where its merge node's code begins and every forward branch to
    // it is a `br` from inside.
    void emitStructuredTree(u32 X, WasmCFGPlan* plan, IRFunc* fn,
                            WasmFnCtx* ctx, String* out)
    {
        IRBlock* b = (IRBlock*)fn.blocks().get(X);
        if (plan._loopHeader[X])
            out.appendFormat("    loop $L%lu ;; %s\n", X,
                             b.name() == 0 ? "?" : b.name().cString());
        Array* kids = (Array*)plan._mergeKids.get(X);
        for (u32 j = kids.count(); j > (u32)0; j = j - (u32)1)
            out.appendFormat("    block $B%lu\n",
                             ((Number*)kids.get(j - (u32)1)).asU32());
        if (!plan._loopHeader[X])
            out.appendFormat("    ;; %s\n", b.name() == 0 ? "?" : b.name().cString());
        IRInsn* tail = tailCallableInsn(b, fn, ctx);
        for (u32 k = (u32)0; k < b.insns().count(); k = k + (u32)1) {
            IRInsn* one = (IRInsn*)b.insns().get(k);
            if (one == tail) continue;   // fused into return_call below
            emitInsn(one, fn, ctx, out);
        }
        if (tail != (IRInsn*)0) emitTailCall(tail, fn, ctx, out);
        else emitStructuredTerminator(b.term(), X, plan, fn, ctx, out);
        for (u32 j = (u32)0; j < kids.count(); j = j + (u32)1) {
            u32 kid = ((Number*)kids.get(j)).asU32();
            IRBlock* kb = (IRBlock*)fn.blocks().get(kid);
            out.appendFormat("    end ;; $B%lu — %s\n", kid,
                             kb.name() == 0 ? "?" : kb.name().cString());
            emitStructuredTree(kid, plan, fn, ctx, out);
        }
        if (plan._loopHeader[X])
            out.appendFormat("    end ;; $L%lu\n", X);
    }

    // ── Generated runtime ────────────────────────────────────────────────
    // Verbatim from the original: the 40-byte-header allocator (size-class
    // free lists over a bump region), ARC, the intrusive weak chain, dealloc
    // iteration, and the _xtc_new_* stubs.
    // link-libs: the app's runtime is the ONE runtime — export the entry
    // points a library imports (the twin of the oracle's X() block).
    String* rtExp(String* n)
    {
        String* s = String.withCString("");
        if (_linkLibs) s.appendFormat(" (export \"%s\")", n.cString());
        return s;
    }

    // `  (data (i32.const A) "…") ;; c` as a passive segment, its address and
    // length (bytes of the literal: `\xx` is one). As the reference.
    String* passiveSegment(String* seg, u32* addr, u32* len)
    {
        u32 c = (u32)0;
        String* key = String.withCString("(i32.const ");
        while (c + (u32)11 <= seg.byteLength() && !seg.substringBytes(c, (u32)11).equals(key))
            c = c + (u32)1;
        u32 v = (u32)0;
        u32 i = c + (u32)11;
        while (i < seg.byteLength() && seg.byteAt(i) >= (u8)'0' && seg.byteAt(i) <= (u8)'9') {
            v = v * (u32)10 + (u32)(seg.byteAt(i) - (u8)'0');
            i = i + (u32)1;
        }
        *addr = v;
        u32 q = seg.indexOfByte((u8)'"');
        u32 q2 = seg.byteLength();
        while (q2 > (u32)1 && !(seg.byteAt(q2 - (u32)2) == (u8)'"' && seg.byteAt(q2 - (u32)1) == (u8)')'))
            q2 = q2 - (u32)1;
        q2 = q2 - (u32)2;
        u32 n = (u32)0;
        u32 k = q + (u32)1;
        while (k < q2) {
            if (seg.byteAt(k) == (u8)92) k = k + (u32)2;
            n = n + (u32)1;
            k = k + (u32)1;
        }
        *len = n;
        String* r = String.withCString("  (data ");
        r.append(seg.substringFromByte(q));
        return r;
    }

    // The threaded runtime: the allocator's globals as words in memory, the
    // functions that touch them (and the weak chain) under one re-entrant
    // lock, compare-and-swap retain and release. Text as the reference's
    // threadedRuntime.
    String* threadedRuntime(String* fns)
    {
        u32 heapW = _rtWords;
        u32 lockW = _rtWords + (u32)8;
        u32 depthW = _rtWords + (u32)12;
        String* sep = String.withCString("\n  (func ");
        Array* chunks = new Array();
        u32 start = (u32)0;
        u32 at = (u32)0;
        while (at + (u32)9 <= fns.byteLength()) {
            if (fns.byteAt(at) == (u8)10 && fns.substringBytes(at, (u32)9).equals(sep)) {
                chunks.add((Object*)fns.substringBytes(start, at - start));
                start = at + (u32)9;
                at = start;
                continue;
            }
            at = at + (u32)1;
        }
        chunks.add((Object*)fns.substringFromByte(start));
        String* out = String.withCString("");
        String* wrappers = String.withCString("");
        String* heapNl = String.withCString("$__heap\n");
        String* binsNl = String.withCString("$__bins\n");
        String* fileCall = String.withCString("call $__xtc_file\n");
        String* close = String.withCString("\n  )");
        for (u32 i = (u32)0; i < chunks.count(); i = i + (u32)1) {
            String* f = (String*)chunks.get(i);
            if (i > (u32)0) {
                String* g = String.withString(sep);
                g.append(f);
                f = g;
            }
            String* name = (String*)0;
            if (i > (u32)0) {
                u32 e = (u32)9;
                while (e < f.byteLength() && f.byteAt(e) != (u8)' ' && f.byteAt(e) != (u8)10)
                    e = e + (u32)1;
                name = f.substringBytes((u32)9, e - (u32)9);
            }
            bool touches = f.contains(heapNl) || f.contains(binsNl) || f.contains(fileCall);
            if (name != (String*)0 && (name.equals(String.withCString("$__xtc_retain"))
                                       || name.equals(String.withCString("$__xtc_release")))) {
                out.append(name.equals(String.withCString("$__xtc_retain")) ? atomicRetain() : atomicRelease());
                // Whatever follows the function's closing `  )`.
                u32 end = (u32)0;
                while (end + (u32)4 <= f.byteLength() && !f.substringBytes(end, (u32)4).equals(close))
                    end = end + (u32)1;
                out.append(f.substringFromByte(end + (u32)4));
                continue;
            }
            if (name != (String*)0 && (touches || name.hasPrefix(String.withCString("$_xtc_weak_"))
                                       || name.hasPrefix(String.withCString("$_xtc_simd_")))) {
                // The body as $name__nl; $name takes the lock around it.
                u32 hdrEnd = (u32)1;
                while (hdrEnd < f.byteLength() && f.byteAt(hdrEnd) != (u8)10)
                    hdrEnd = hdrEnd + (u32)1;
                String* hdr = f.substringBytes((u32)1, hdrEnd - (u32)1);
                String* sig = hdr.substringFromByte((u32)8 + name.byteLength());
                String* g = f.substringBytes((u32)0, (u32)9);
                g.append(name);
                g.appendCString("__nl");
                g.append(f.substringFromByte((u32)9 + name.byteLength()));
                // The exports go to the wrapper (sig carries them), not to
                // the body: one name, one export (#2165). As the reference.
                f = Wasm32.withoutHeaderExports(g);
                String* args = String.withCString("");
                bool result = sig.contains(String.withCString("(result"));
                // The result's own type: the registry's span is an i64.
                u8* rty = sig.contains(String.withCString("(result i64)")) ? "i64" : "i32";
                String* pkw = String.withCString("(param ");
                u32 t = (u32)0;
                while (t + (u32)7 <= sig.byteLength()) {
                    if (sig.substringBytes(t, (u32)7).equals(pkw) && (t == (u32)0 || sig.byteAt(t - (u32)1) == (u8)' ')) {
                        u32 a0 = t + (u32)7;
                        u32 a1 = a0;
                        while (a1 < sig.byteLength() && sig.byteAt(a1) != (u8)' ')
                            a1 = a1 + (u32)1;
                        args.appendFormat("    local.get %s\n", sig.substringBytes(a0, a1 - a0).cString());
                        t = a1;
                        continue;
                    }
                    t = t + (u32)1;
                }
                // The loader allocates thread stacks and sync words from the heap.
                u8* ex = sig.contains(String.withCString("(export ")) ? ""
                       : (name.equals(String.withCString("$_xtc_alloc")) ? " (export \"_xtc_alloc\")"
                       : (name.equals(String.withCString("$_xtc_free")) ? " (export \"_xtc_free\")" : ""));
                String* rloc = String.withFormat("    (local $__r %s)\n", rty);
                wrappers.appendFormat("  (func %s%s%s\n%s    call $__xt_lock\n%s    call %s__nl\n%s    call $__xt_unlock\n%s  )\n",
                                      name.cString(), ex, sig.cString(), result ? rloc.cString() : "",
                                      args.cString(), name.cString(),
                                      result ? "    local.set $__r\n" : "", result ? "    local.get $__r\n" : "");
            }
            out.append(f);
        }
        String* r = out.replacing(String.withCString("global.get $__heap\n"), String.withCString("call $__heap_get\n"));
        r = r.replacing(String.withCString("global.set $__heap\n"), String.withCString("call $__heap_set\n"));
        r = r.replacing(String.withCString("global.get $__bins\n"), String.withCString("call $__bins_get\n"));
        r = r.replacing(String.withCString("global.set $__bins\n"), String.withCString("call $__bins_set\n"));
        r = r.replacing(String.withCString("global.get $__freed\n"), String.withCString("call $__freed_get\n"));
        r = r.replacing(String.withCString("global.set $__freed\n"), String.withCString("call $__freed_set\n"));
        if (_needsSimd) {
            r = r.replacing(String.withCString("global.get $__simd\n"), String.withCString("call $__simd_get\n"));
            r = r.replacing(String.withCString("global.set $__simd\n"), String.withCString("call $__simd_set\n"));
        }
        String* h = String.withString(r);
        h.append(wrappers);
        h.appendFormat(""
            "  (func $__heap_get (result i32)\n    i32.const %lu\n    i32.atomic.load\n  )\n"
            "  (func $__heap_set (param $v i32)\n    i32.const %lu\n    local.get $v\n    i32.atomic.store\n  )\n"
            "  (func $__bins_get (result i32)\n    i32.const %lu\n    i32.atomic.load\n  )\n"
            "  (func $__bins_set (param $v i32)\n    i32.const %lu\n    local.get $v\n    i32.atomic.store\n  )\n"
            "  (func $__freed_get (result i32)\n    i32.const %lu\n    i32.atomic.load\n  )\n"
            "  (func $__freed_set (param $v i32)\n    i32.const %lu\n    local.get $v\n    i32.atomic.store\n  )\n",
            heapW, heapW, _rtWords + (u32)24, _rtWords + (u32)24, _rtWords + (u32)28, _rtWords + (u32)28);
        // The registry's table (#1544), past the loader's TLS key counter at +16.
        if (_needsSimd)
            h.appendFormat(""
                "  (func $__simd_get (result i32)\n    i32.const %lu\n    i32.atomic.load\n  )\n"
                "  (func $__simd_set (param $v i32)\n    i32.const %lu\n    local.get $v\n    i32.atomic.store\n  )\n",
                _rtWords + (u32)20, _rtWords + (u32)20);
        // The lock: the owner's __tid in lockW (0 free), the depth in depthW.
        h.appendFormat(""
            "  (func $__xt_lock\n    (local $o i32)\n"
            "    i32.const %lu\n    i32.atomic.load\n    global.get $__tid\n    i32.eq\n"
            "    if\n      i32.const %lu\n      i32.const %lu\n      i32.load\n      i32.const 1\n      i32.add\n      i32.store\n      return\n    end\n"
            "    loop $spin\n"
            "      i32.const %lu\n      i32.const 0\n      global.get $__tid\n      i32.atomic.rmw.cmpxchg\n      local.tee $o\n      i32.eqz\n"
            "      if\n        i32.const %lu\n        i32.const 1\n        i32.store\n        return\n      end\n"
            "      ;; asleep while the owner the exchange saw still holds it (never 0)\n"
            "      i32.const %lu\n      local.get $o\n      i64.const -1\n      memory.atomic.wait32\n      drop\n"
            "      br $spin\n"
            "    end\n  )\n",
            lockW, depthW, depthW, lockW, depthW, lockW);
        h.appendFormat(""
            "  (func $__xt_unlock\n    (local $d i32)\n"
            "    i32.const %lu\n    i32.load\n    i32.const 1\n    i32.sub\n    local.set $d\n"
            "    i32.const %lu\n    local.get $d\n    i32.store\n"
            "    local.get $d\n    i32.eqz\n"
            "    if\n      i32.const %lu\n      i32.const 0\n      i32.atomic.store\n"
            "      i32.const %lu\n      i32.const 1\n      memory.atomic.notify\n      drop\n    end\n  )\n",
            depthW, depthW, lockW, lockW);
        return h;
    }

    // A program that makes forward headers (#636; _needsFwd) has its retain
    // and release step from an inner instance to its outermost owner first;
    // any other program has none to meet, and its runtime stays as it was.
    String* fwdWalk(void)
    {
        if (!_needsFwd) return String.withCString("");
        return String.withCString("    local.get $p\n    call $_xtc_fwd_owner\n    local.set $p\n");
    }

    // An element of an array of instances counts its array (#636): the arena
    // says which, or 0 for any other pointer.
    String* caLocal(void)
    {
        if (!_needsCa) return String.withCString("");
        return String.withCString("    (local $ca i32)\n");
    }
    String* caWalk(String* v)
    {
        if (!_needsCa) return String.withCString("");
        return String.withFormat("    local.get $%s\n    call $_xtc_classarray_block\n    local.tee $ca\n"
                                 "    if\n      local.get $ca\n      local.set $%s\n    end\n", v.cString(), v.cString());
    }

    String* atomicRetain(void)
    {
        return String.withFormat(""
            "\n  (func $__xtc_retain (param $p i32)\n"
            "    (local $rc i32)\n"
            "%s"
            "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
            "    if\n      return\n    end\n"
            "%s%s"
            "    loop $again\n"
            "      local.get $p\n      i32.const 4\n      i32.sub\n      i32.atomic.load\n"
            "      local.tee $rc\n      i32.eqz\n"
            "      if\n        return\n      end\n"
            "      local.get $p\n      i32.const 4\n      i32.sub\n"
            "      local.get $rc\n      local.get $rc\n      i32.const 1\n      i32.add\n"
            "      i32.atomic.rmw.cmpxchg\n      local.get $rc\n      i32.ne\n      br_if $again\n"
            "    end\n  )\n",
            caLocal().cString(), caWalk(String.withCString("p")).cString(), fwdWalk().cString());
    }

    String* atomicRelease(void)
    {
        return String.withFormat(""
            "\n  (func $__xtc_release (param $p i32)\n"
            "    (local $rc i32)\n"
            "%s"
            "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
            "    if\n      return\n    end\n"
            "%s%s"
            "    loop $again\n"
            "      local.get $p\n      i32.const 4\n      i32.sub\n      i32.atomic.load\n"
            "      local.tee $rc\n      i32.eqz\n"
            "      if\n        return\n      end\n"
            "      local.get $p\n      i32.const 4\n      i32.sub\n"
            "      local.get $rc\n      local.get $rc\n      i32.const 1\n      i32.sub\n"
            "      i32.atomic.rmw.cmpxchg\n      local.get $rc\n      i32.ne\n      br_if $again\n"
            "    end\n"
            "    local.get $rc\n    i32.const 1\n    i32.eq\n"
            "    if\n      local.get $p\n      call $_xtc_dealloc\n    end\n  )\n",
            caLocal().cString(), caWalk(String.withCString("p")).cString(), fwdWalk().cString());
    }

    // The registry of large heap blocks (#1544): par sizes a captured pointer
    // from the block it points into (Par.spanOf), as rt.c's registry lets the
    // native runtimes do. A block of 64 KB and more with no dealloc (numbers,
    // plain structs, C's malloc) is entered as it is made and taken out as
    // it is freed. $__simd is the table, an allocator block: the count, the
    // capacity, a flag set while the table itself is being replaced (whose
    // new block is then not entered), and (start, end) pairs sorted by start.
    // A threaded program keeps $__simd at __xt_rt + 20 and takes the heap's
    // lock around the $_xtc_simd_ functions.
    static u8* simdRegHook(void)
    {
        return "    local.get $d\n    i32.eqz\n"
               "    if\n"
               "      local.get $c\n      local.get $s\n      i32.mul\n      i32.const 65536\n      i32.ge_u\n"
               "      if\n"
               "        local.get $p\n        i32.const 40\n        i32.add\n"
               "        local.get $c\n        local.get $s\n        i32.mul\n"
               "        call $_xtc_simd_reg\n"
               "      end\n"
               "    end\n";
    }

    static u8* simdUnregHook(void)
    {
        return "    local.get $blk\n    i32.load offset=20\n    i32.eqz\n"
               "    if\n"
               "      local.get $blk\n      i32.load offset=12\n      local.get $blk\n      i32.load offset=4\n"
               "      i32.mul\n      i32.const 65536\n      i32.ge_u\n"
               "      if\n"
               "        local.get $blk\n        i32.const 40\n        i32.add\n"
               "        call $_xtc_simd_unreg\n"
               "      end\n"
               "    end\n";
    }

    static u8* simdRuntime(void)
    {
        return ""
        "  (func $__xtc_simd_find (param $p i32) (result i32)\n"
        "    (local $r i32) (local $lo i32) (local $hi i32) (local $m i32)\n"
        "    global.get $__simd\n    local.set $r\n"
        "    i32.const 0\n    local.set $lo\n"
        "    local.get $r\n    i32.load\n    local.set $hi\n"
        "    block $done\n    loop $bs\n"
        "    local.get $lo\n    local.get $hi\n    i32.ge_u\n    br_if $done\n"
        "    local.get $lo\n    local.get $hi\n    i32.add\n    i32.const 1\n    i32.shr_u\n    local.set $m\n"
        "    local.get $r\n    local.get $m\n    i32.const 3\n    i32.shl\n    i32.add\n"
        "    i32.load offset=16\n    local.get $p\n    i32.le_u\n"
        "    if\n      local.get $m\n      i32.const 1\n      i32.add\n      local.set $lo\n"
        "    else\n      local.get $m\n      local.set $hi\n    end\n"
        "    br $bs\n    end\n    end\n"
        "    local.get $lo\n  )\n"
        "  (func $_xtc_simd_reg (param $p i32) (param $bytes i32)\n"
        "    (local $r i32) (local $q i32) (local $cap i32) (local $i i32)\n"
        "    global.get $__simd\n    local.set $r\n"
        "    local.get $r\n"
        "    if\n"
        "      ;; the table's own new block, while the table is replaced\n"
        "      local.get $r\n      i32.load offset=8\n"
        "      if\n        return\n      end\n"
        "    end\n"
        "    ;; full, or none yet\n"
        "    local.get $r\n    i32.eqz\n    local.set $i\n"
        "    local.get $r\n"
        "    if\n"
        "      local.get $r\n      i32.load\n      local.get $r\n      i32.load offset=4\n      i32.ge_u\n"
        "      local.set $i\n"
        "    end\n"
        "    local.get $i\n"
        "    if\n"
        "      ;; a table of twice the room, 64 to start\n"
        "      i32.const 64\n      local.set $cap\n"
        "      local.get $r\n"
        "      if\n"
        "        local.get $r\n        i32.load offset=4\n        i32.const 1\n        i32.shl\n        local.set $cap\n"
        "        local.get $r\n        i32.const 1\n        i32.store offset=8\n"
        "      end\n"
        "      local.get $cap\n      i32.const 3\n      i32.shl\n      i32.const 16\n      i32.add\n"
        "      i32.const 1\n      i32.const 0\n      call $_xtc_alloc\n      local.set $q\n"
        "      local.get $r\n"
        "      if\n"
        "        local.get $q\n        i32.const 16\n        i32.add\n"
        "        local.get $r\n        i32.const 16\n        i32.add\n"
        "        local.get $r\n        i32.load\n        i32.const 3\n        i32.shl\n"
        "        memory.copy\n"
        "        local.get $q\n        local.get $r\n        i32.load\n        i32.store\n"
        "      end\n"
        "      local.get $q\n      local.get $cap\n      i32.store offset=4\n"
        "      local.get $q\n      global.set $__simd\n"
        "      local.get $r\n"
        "      if\n        local.get $r\n        i32.const 40\n        i32.sub\n        call $_xtc_free\n      end\n"
        "      local.get $q\n      local.set $r\n"
        "    end\n"
        "    ;; open a slot at the first entry that starts above p\n"
        "    local.get $r\n    i32.const 16\n    i32.add\n"
        "    local.get $p\n    call $__xtc_simd_find\n    i32.const 3\n    i32.shl\n    i32.add\n"
        "    local.tee $i\n    i32.const 8\n    i32.add\n"
        "    local.get $i\n"
        "    local.get $r\n    i32.const 16\n    i32.add\n"
        "    local.get $r\n    i32.load\n    i32.const 3\n    i32.shl\n    i32.add\n"
        "    local.get $i\n    i32.sub\n"
        "    memory.copy\n"
        "    local.get $i\n    local.get $p\n    i32.store\n"
        "    local.get $i\n    local.get $p\n    local.get $bytes\n    i32.add\n    i32.store offset=4\n"
        "    local.get $r\n    local.get $r\n    i32.load\n    i32.const 1\n    i32.add\n    i32.store\n  )\n"
        "  (func $_xtc_simd_unreg (param $p i32)\n"
        "    (local $r i32) (local $i i32) (local $e i32)\n"
        "    global.get $__simd\n    local.tee $r\n    i32.eqz\n"
        "    if\n      return\n    end\n"
        "    local.get $p\n    call $__xtc_simd_find\n    local.tee $i\n    i32.eqz\n"
        "    if\n      return\n    end\n"
        "    ;; the entry before: the one that starts at p, if any\n"
        "    local.get $r\n    i32.const 8\n    i32.add\n"
        "    local.get $i\n    i32.const 3\n    i32.shl\n    i32.add\n    local.tee $e\n"
        "    i32.load\n    local.get $p\n    i32.ne\n"
        "    if\n      return\n    end\n"
        "    local.get $e\n"
        "    local.get $e\n    i32.const 8\n    i32.add\n"
        "    local.get $r\n    i32.load\n    local.get $i\n    i32.sub\n    i32.const 3\n    i32.shl\n"
        "    memory.copy\n"
        "    local.get $r\n    local.get $r\n    i32.load\n    i32.const 1\n    i32.sub\n    i32.store\n  )\n"
        "  (func $_xtc_simd_span%s (param $p i32) (result i64)\n"
        "    (local $r i32) (local $i i32) (local $e i32)\n"
        "    global.get $__simd\n    local.tee $r\n    i32.eqz\n"
        "    if\n      i64.const -1\n      return\n    end\n"
        "    local.get $p\n    call $__xtc_simd_find\n    local.tee $i\n    i32.eqz\n"
        "    if\n      i64.const -1\n      return\n    end\n"
        "    local.get $r\n    i32.const 8\n    i32.add\n"
        "    local.get $i\n    i32.const 3\n    i32.shl\n    i32.add\n    local.tee $e\n"
        "    i32.load offset=4\n    local.get $p\n    i32.le_u\n"
        "    if\n      i64.const -1\n      return\n    end\n"
        "    local.get $e\n    i32.load offset=4\n    local.get $p\n    i32.sub\n    i64.extend_i32_u\n  )\n";
    }

    void emitRuntime(String* out)
    {
        String* deallocTy;
        {
            Array* one = new Array();
            one.add((Object*)String.withCString("I32"));
            deallocTy = indirectTypeFor(one, (String*)0);
        }

        // The allocator is SEGREGATED BY SIZE over the bump region, as the
        // original's: a lazily allocated table of 129 exact small lists (up
        // to 1024 bytes) and 8 classes per power of two above; allocation
        // scans the table from the request's size up and splits, free pushes
        // on the block's list, and the sweep on growth merges by address and
        // puts each run back on the list for its size.
        out.appendFormat(
        "  (func $__xtc_log2 (param $sz i32) (result i32)\n"
        "    (local $k i32) (local $t i32)\n"
        "    ;; floor(log2(sz)): halve by 16, 8, 4, 2, 1 bits (no i32.clz in the\n"
        "    ;; module builder)\n"
        "    local.get $sz\n"
        "    local.set $t\n"
        "    local.get $t\n"
        "    i32.const 65536\n"
        "    i32.ge_u\n"
        "    if\n"
        "      local.get $t\n"
        "      i32.const 16\n"
        "      i32.shr_u\n"
        "      local.set $t\n"
        "      i32.const 16\n"
        "      local.set $k\n"
        "    end\n"
        "    local.get $t\n"
        "    i32.const 256\n"
        "    i32.ge_u\n"
        "    if\n"
        "      local.get $t\n"
        "      i32.const 8\n"
        "      i32.shr_u\n"
        "      local.set $t\n"
        "      local.get $k\n"
        "      i32.const 8\n"
        "      i32.add\n"
        "      local.set $k\n"
        "    end\n"
        "    local.get $t\n"
        "    i32.const 16\n"
        "    i32.ge_u\n"
        "    if\n"
        "      local.get $t\n"
        "      i32.const 4\n"
        "      i32.shr_u\n"
        "      local.set $t\n"
        "      local.get $k\n"
        "      i32.const 4\n"
        "      i32.add\n"
        "      local.set $k\n"
        "    end\n"
        "    local.get $t\n"
        "    i32.const 4\n"
        "    i32.ge_u\n"
        "    if\n"
        "      local.get $t\n"
        "      i32.const 2\n"
        "      i32.shr_u\n"
        "      local.set $t\n"
        "      local.get $k\n"
        "      i32.const 2\n"
        "      i32.add\n"
        "      local.set $k\n"
        "    end\n"
        "    local.get $t\n"
        "    i32.const 2\n"
        "    i32.ge_u\n"
        "    if\n"
        "      local.get $k\n"
        "      i32.const 1\n"
        "      i32.add\n"
        "      local.set $k\n"
        "    end\n"
        "    local.get $k\n"
        "  )\n"
        "  (func $__xtc_grid (param $sz i32) (result i32)\n"
        "    (local $s i32)\n"
        "    ;; a size over 1024 rounds up to its class's step (8 classes per power\n"
        "    ;; of two): [2^k, 2^(k+1)) in steps of 2^(k-3)\n"
        "    i32.const 1\n"
        "    local.get $sz\n"
        "    call $__xtc_log2\n"
        "    i32.const 3\n"
        "    i32.sub\n"
        "    i32.shl\n"
        "    local.tee $s\n"
        "    i32.const 1\n"
        "    i32.sub\n"
        "    local.get $sz\n"
        "    i32.add\n"
        "    i32.const 0\n"
        "    local.get $s\n"
        "    i32.sub\n"
        "    i32.and\n"
        "  )\n"
        "  (func $__xtc_cls (param $sz i32) (result i32)\n"
        "    (local $k i32)\n"
        "    ;; the table slot (a byte offset) of a size over 1024: word 130 is\n"
        "    ;; [1024, 1152), and each power of two has 8 classes of 2^(k-3) bytes\n"
        "    local.get $sz\n"
        "    call $__xtc_log2\n"
        "    local.tee $k\n"
        "    i32.const 10\n"
        "    i32.sub\n"
        "    i32.const 3\n"
        "    i32.shl\n"
        "    i32.const 130\n"
        "    i32.add\n"
        "    local.get $sz\n"
        "    local.get $k\n"
        "    i32.const 3\n"
        "    i32.sub\n"
        "    i32.shr_u\n"
        "    i32.const 7\n"
        "    i32.and\n"
        "    i32.add\n"
        "    i32.const 2\n"
        "    i32.shl\n"
        "  )\n"
        "  (func $__xtc_file (param $p i32) (param $sz i32)\n"
        "    (local $b i32) (local $s i32)\n"
        "    ;; put a free block on the list for its size: its exact size's list up\n"
        "    ;; to 1024 bytes, its size class's list above (#2166)\n"
        "    call $__xtc_bins\n"
        "    local.set $b\n"
        "    local.get $sz\n"
        "    i32.const 1024\n"
        "    i32.le_u\n"
        "    if\n"
        "      local.get $b\n"
        "      local.get $sz\n"
        "      i32.const 1\n"
        "      i32.shr_u\n"
        "      i32.add\n"
        "      local.set $s\n"
        "    else\n"
        "      local.get $b\n"
        "      local.get $sz\n"
        "      call $__xtc_cls\n"
        "      i32.add\n"
        "      local.set $s\n"
        "    end\n"
        "    local.get $p\n"
        "    local.get $sz\n"
        "    i32.store\n"
        "    local.get $p\n"
        "    local.get $s\n"
        "    i32.load\n"
        "    i32.store offset=4\n"
        "    local.get $s\n"
        "    local.get $p\n"
        "    i32.store\n"
        "  )\n"
        "  (func $_xtc_alloc%s (param $c i32) (param $s i32) (param $d i32) (result i32)\n"
        "    (local $b i32) (local $p i32) (local $end i32) (local $total i32)\n"
        "    (local $cur i32) (local $sz i32) (local $rem i32) (local $bin i32)\n"
        "    (local $swept i32)\n"
        "    local.get $c\n"
        "    local.get $s\n"
        "    i32.mul\n"
        "    local.set $b\n"
        "    local.get $b\n"
        "    i32.const 16\n"
        "    i32.lt_u\n"
        "    if\n"
        "      i32.const 16\n"
        "      local.set $b\n"
        "    end\n"
        "    local.get $b\n"
        "    i32.const 40\n"
        "    i32.add\n"
        "    i32.const 7\n"
        "    i32.add\n"
        "    i32.const -8\n"
        "    i32.and\n"
        "    local.set $total\n"
        "    ;; over 1024 bytes a block takes its size class's upper bound, so it\n"
        "    ;; goes back on the list it came from when freed (#2166)\n"
        "    local.get $total\n"
        "    i32.const 1024\n"
        "    i32.gt_u\n"
        "    if\n"
        "      local.get $total\n"
        "      call $__xtc_grid\n"
        "      local.set $total\n"
        "    end\n"
        "    loop $retry\n"
        "    ;; the size lists from the request's size up: a bounded scan of the\n"
        "    ;; table, then a split if the block found is bigger than asked\n"
        "    call $__xtc_bins\n"
        "    local.set $end\n"
        "    local.get $total\n"
        "    i32.const 1024\n"
        "    i32.le_u\n"
        "    if\n"
        "      local.get $total\n"
        "      i32.const 1\n"
        "      i32.shr_u\n"
        "      local.set $bin\n"
        "    else\n"
        "      local.get $total\n"
        "      call $__xtc_cls\n"
        "      local.set $bin\n"
        "    end\n"
        "    block $bdone\n"
        "    loop $bscan\n"
        "    local.get $bin\n"
        "    i32.const 1220\n"
        "    i32.gt_u\n"
        "    br_if $bdone\n"
        "    local.get $end\n"
        "    local.get $bin\n"
        "    i32.add\n"
        "    local.tee $p\n"
        "    i32.load\n"
        "    local.tee $cur\n"
        "    if\n"
        "      ;; pop it off its list\n"
        "      local.get $p\n"
        "      local.get $cur\n"
        "      i32.load offset=4\n"
        "      i32.store\n"
        "      local.get $cur\n"
        "      i32.load\n"
        "      local.set $sz\n"
        "      local.get $sz\n"
        "      local.get $total\n"
        "      i32.sub\n"
        "      local.tee $rem\n"
        "      i32.const 64\n"
        "      i32.ge_u\n"
        "      if\n"
        "        ;; split: the remainder after the taken part goes on its own list\n"
        "        local.get $cur\n"
        "        local.get $total\n"
        "        i32.add\n"
        "        local.get $rem\n"
        "        call $__xtc_file\n"
        "      else\n"
        "        ;; take the whole block\n"
        "        local.get $sz\n"
        "        local.set $total\n"
        "      end\n"
        "      local.get $cur\n"
        "      local.set $p\n"
        "      ;; ZERO the reused payload (fresh memory arrives zeroed; reused must too)\n"
        "      local.get $p\n"
        "      i32.const 40\n"
        "      i32.add\n"
        "      i32.const 0\n"
        "      local.get $total\n"
        "      i32.const 40\n"
        "      i32.sub\n"
        "      memory.fill\n"
        "      local.get $p\n"
        "      local.get $total\n"
        "      local.get $c\n"
        "      local.get $s\n"
        "      local.get $d\n"
        "      call $__xtc_hdr\n"
        "      local.get $p\n"
        "      i32.const 40\n"
        "      i32.add\n"
        "      return\n"
        "    end\n"
        "    local.get $bin\n"
        "    i32.const 4\n"
        "    i32.add\n"
        "    local.set $bin\n"
        "    br $bscan\n"
        "    end\n"
        "    end\n"
        "    ;; no fit: bump, growing the memory as needed\n"
        "    global.get $__heap\n"
        "    local.set $p\n"
        "    local.get $p\n"
        "    local.get $total\n"
        "    i32.add\n"
        "    local.set $end\n"
        "    ;; the heap would grow: merge the free lists by address once, then look\n"
        "    ;; again (#1997, #2166)\n"
        "    memory.size\n"
        "    i32.const 16\n"
        "    i32.shl\n"
        "    local.get $end\n"
        "    i32.lt_u\n"
        "    local.get $swept\n"
        "    i32.eqz\n"
        "    i32.and\n"
        "    ;; and enough has been freed since the last sweep (an eighth of the\n"
        "    ;; heap): a program leaving many small gaps otherwise sorts them again\n"
        "    ;; for every megabyte it grows (#2196)\n"
        "    global.get $__freed\n"
        "    memory.size\n"
        "    i32.const 16\n"
        "    i32.shl\n"
        "    global.get $__heap_base\n"
        "    i32.sub\n"
        "    i32.const 3\n"
        "    i32.shr_u\n"
        "    i32.ge_u\n"
        "    i32.and\n"
        "    if\n"
        "      i32.const 1\n"
        "      local.set $swept\n"
        "      call $__xtc_sweep\n"
        "      br_if $retry\n"
        "    end\n"
        "    block $grown\n"
        "    loop $g\n"
        "    memory.size\n"
        "    i32.const 16\n"
        "    i32.shl\n"
        "    local.get $end\n"
        "    i32.ge_u\n"
        "    br_if $grown\n"
        "    i32.const 16\n"
        "    memory.grow\n"
        "    i32.const -1\n"
        "    i32.eq\n"
        "    if\n"
        "      unreachable\n"
        "    end\n"
        "    br $g\n"
        "    end\n"
        "    end\n"
        "    local.get $end\n"
        "    global.set $__heap\n"
        "    local.get $p\n"
        "    local.get $total\n"
        "    local.get $c\n"
        "    local.get $s\n"
        "    local.get $d\n"
        "    call $__xtc_hdr\n"
        "    end\n"
        "    local.get $p\n"
        "    i32.const 40\n"
        "    i32.add\n"
        "  )\n"
        "  (func $__xtc_sweep (result i32)\n"
        "    (local $t i32) (local $i i32) (local $cur i32) (local $nx i32) (local $head i32)\n"
        "    (local $moved i32) (local $list i32) (local $tail i32) (local $p i32) (local $q i32)\n"
        "    (local $e i32) (local $in i32) (local $ps i32) (local $qs i32) (local $merges i32)\n"
        "    ;; every size's list onto one list, before the heap grows: sorted by\n"
        "    ;; address, neighbours merged, and each merged run put back on the list\n"
        "    ;; for its size, so space freed in small blocks still serves a large\n"
        "    ;; request while a small request never walks past the small blocks\n"
        "    ;; (#1997, #2166)\n"
        "    global.get $__bins\n"
        "    local.tee $t\n"
        "    i32.eqz\n"
        "    if\n"
        "      i32.const 0\n"
        "      global.set $__freed\n"
        "      i32.const 0\n"
        "      return\n"
        "    end\n"
        "    i32.const 0\n"
        "    global.set $__freed\n"
        "    i32.const 0\n"
        "    local.set $head\n"
        "    i32.const 0\n"
        "    local.set $i\n"
        "    block $bdone\n"
        "    loop $bins\n"
        "    local.get $i\n"
        "    i32.const 306\n"
        "    i32.ge_u\n"
        "    br_if $bdone\n"
        "    local.get $t\n"
        "    local.get $i\n"
        "    i32.const 2\n"
        "    i32.shl\n"
        "    i32.add\n"
        "    local.tee $e\n"
        "    i32.load\n"
        "    local.set $cur\n"
        "    local.get $e\n"
        "    i32.const 0\n"
        "    i32.store\n"
        "    block $ldone\n"
        "    loop $lwalk\n"
        "    local.get $cur\n"
        "    i32.eqz\n"
        "    br_if $ldone\n"
        "    local.get $cur\n"
        "    i32.load offset=4\n"
        "    local.set $nx\n"
        "    local.get $cur\n"
        "    local.get $head\n"
        "    i32.store offset=4\n"
        "    local.get $cur\n"
        "    local.set $head\n"
        "    i32.const 1\n"
        "    local.set $moved\n"
        "    local.get $nx\n"
        "    local.set $cur\n"
        "    br $lwalk\n"
        "    end\n"
        "    end\n"
        "    local.get $i\n"
        "    i32.const 1\n"
        "    i32.add\n"
        "    local.set $i\n"
        "    br $bins\n"
        "    end\n"
        "    end\n"
        "    local.get $moved\n"
        "    i32.eqz\n"
        "    if\n"
        "      i32.const 0\n"
        "      return\n"
        "    end\n"
        "    ;; a merge sort of the list by address, runs doubling each pass\n"
        "    local.get $head\n"
        "    local.set $list\n"
        "    i32.const 1\n"
        "    local.set $in\n"
        "    block $sorted\n"
        "    loop $pass\n"
        "    local.get $list\n"
        "    local.set $p\n"
        "    i32.const 0\n"
        "    local.set $list\n"
        "    i32.const 0\n"
        "    local.set $tail\n"
        "    i32.const 0\n"
        "    local.set $merges\n"
        "    block $pdone\n"
        "    loop $runs\n"
        "    local.get $p\n"
        "    i32.eqz\n"
        "    br_if $pdone\n"
        "    local.get $merges\n"
        "    i32.const 1\n"
        "    i32.add\n"
        "    local.set $merges\n"
        "    local.get $p\n"
        "    local.set $q\n"
        "    i32.const 0\n"
        "    local.set $ps\n"
        "    block $qset\n"
        "    loop $step\n"
        "    local.get $ps\n"
        "    i32.const 1\n"
        "    i32.add\n"
        "    local.set $ps\n"
        "    local.get $q\n"
        "    i32.load offset=4\n"
        "    local.tee $q\n"
        "    i32.eqz\n"
        "    br_if $qset\n"
        "    local.get $ps\n"
        "    local.get $in\n"
        "    i32.lt_u\n"
        "    br_if $step\n"
        "    end\n"
        "    end\n"
        "    local.get $in\n"
        "    local.set $qs\n"
        "    block $mdone\n"
        "    loop $merge\n"
        "    local.get $ps\n"
        "    i32.eqz\n"
        "    if\n"
        "      local.get $qs\n"
        "      i32.eqz\n"
        "      local.get $q\n"
        "      i32.eqz\n"
        "      i32.or\n"
        "      br_if $mdone\n"
        "      local.get $q\n"
        "      local.set $e\n"
        "      local.get $q\n"
        "      i32.load offset=4\n"
        "      local.set $q\n"
        "      local.get $qs\n"
        "      i32.const 1\n"
        "      i32.sub\n"
        "      local.set $qs\n"
        "    else\n"
        "      local.get $qs\n"
        "      i32.eqz\n"
        "      local.get $q\n"
        "      i32.eqz\n"
        "      i32.or\n"
        "      local.get $p\n"
        "      local.get $q\n"
        "      i32.le_u\n"
        "      i32.or\n"
        "      if\n"
        "        local.get $p\n"
        "        local.set $e\n"
        "        local.get $p\n"
        "        i32.load offset=4\n"
        "        local.set $p\n"
        "        local.get $ps\n"
        "        i32.const 1\n"
        "        i32.sub\n"
        "        local.set $ps\n"
        "      else\n"
        "        local.get $q\n"
        "        local.set $e\n"
        "        local.get $q\n"
        "        i32.load offset=4\n"
        "        local.set $q\n"
        "        local.get $qs\n"
        "        i32.const 1\n"
        "        i32.sub\n"
        "        local.set $qs\n"
        "      end\n"
        "    end\n"
        "    local.get $tail\n"
        "    if\n"
        "      local.get $tail\n"
        "      local.get $e\n"
        "      i32.store offset=4\n"
        "    else\n"
        "      local.get $e\n"
        "      local.set $list\n"
        "    end\n"
        "    local.get $e\n"
        "    local.set $tail\n"
        "    br $merge\n"
        "    end\n"
        "    end\n"
        "    local.get $q\n"
        "    local.set $p\n"
        "    br $runs\n"
        "    end\n"
        "    end\n"
        "    local.get $tail\n"
        "    i32.const 0\n"
        "    i32.store offset=4\n"
        "    local.get $merges\n"
        "    i32.const 1\n"
        "    i32.le_u\n"
        "    br_if $sorted\n"
        "    local.get $in\n"
        "    i32.const 1\n"
        "    i32.shl\n"
        "    local.set $in\n"
        "    br $pass\n"
        "    end\n"
        "    end\n"
        "    ;; neighbours merged: a block that ends where the next begins absorbs it\n"
        "    local.get $list\n"
        "    local.set $cur\n"
        "    block $cdone\n"
        "    loop $join\n"
        "    local.get $cur\n"
        "    i32.load offset=4\n"
        "    local.tee $nx\n"
        "    i32.eqz\n"
        "    br_if $cdone\n"
        "    local.get $cur\n"
        "    local.get $cur\n"
        "    i32.load\n"
        "    i32.add\n"
        "    local.get $nx\n"
        "    i32.eq\n"
        "    if\n"
        "      local.get $cur\n"
        "      local.get $cur\n"
        "      i32.load\n"
        "      local.get $nx\n"
        "      i32.load\n"
        "      i32.add\n"
        "      i32.store\n"
        "      local.get $cur\n"
        "      local.get $nx\n"
        "      i32.load offset=4\n"
        "      i32.store offset=4\n"
        "    else\n"
        "      local.get $nx\n"
        "      local.set $cur\n"
        "    end\n"
        "    br $join\n"
        "    end\n"
        "    end\n"
        "    ;; each run back on the list for its size\n"
        "    local.get $list\n"
        "    local.set $cur\n"
        "    block $rdone\n"
        "    loop $refile\n"
        "    local.get $cur\n"
        "    i32.eqz\n"
        "    br_if $rdone\n"
        "    local.get $cur\n"
        "    i32.load offset=4\n"
        "    local.set $nx\n"
        "    local.get $cur\n"
        "    i32.load\n"
        "    local.set $e\n"
        "    local.get $cur\n"
        "    local.get $e\n"
        "    call $__xtc_file\n"
        "    local.get $nx\n"
        "    local.set $cur\n"
        "    br $refile\n"
        "    end\n"
        "    end\n"
        "    i32.const 1\n"
        "  )\n"
        "  (func $__xtc_bins (result i32)\n"
        "    (local $p i32) (local $end i32)\n"
        "    global.get $__bins\n"
        "    local.tee $p\n"
        "    if\n"
        "      local.get $p\n"
        "      return\n"
        "    end\n"
        "    ;; the heads of every size's list, from the bump frontier, where memory\n"
        "    ;; is still zero: 129 exact small sizes (up to 1024 bytes) and 176 large\n"
        "    ;; classes of 8 per power of two (306 words)\n"
        "    global.get $__heap\n"
        "    local.set $p\n"
        "    local.get $p\n"
        "    i32.const 1232\n"
        "    i32.add\n"
        "    local.set $end\n"
        "    block $grown\n"
        "    loop $g\n"
        "    memory.size\n"
        "    i32.const 16\n"
        "    i32.shl\n"
        "    local.get $end\n"
        "    i32.ge_u\n"
        "    br_if $grown\n"
        "    i32.const 16\n"
        "    memory.grow\n"
        "    i32.const -1\n"
        "    i32.eq\n"
        "    if\n"
        "      unreachable\n"
        "    end\n"
        "    br $g\n"
        "    end\n"
        "    end\n"
        "    local.get $end\n"
        "    global.set $__heap\n"
        "    local.get $p\n"
        "    global.set $__bins\n"
        "    local.get $p\n"
        "  )\n"
        "  (func $__xtc_hdr (param $p i32) (param $total i32) (param $c i32)"
        " (param $s i32) (param $d i32)\n"
        "    local.get $p\n    i32.const 1481920322\n    i32.store\n"
        "    local.get $p\n    i32.const 4\n    i32.add\n    local.get $s\n    i32.store\n"
        "    local.get $p\n    i32.const 12\n    i32.add\n    local.get $c\n    i32.store\n"
        "    local.get $p\n    i32.const 20\n    i32.add\n    local.get $d\n    i32.store\n"
        "    local.get $p\n    i32.const 28\n    i32.add\n    i32.const 0\n    i32.store\n"
        "    local.get $p\n    i32.const 32\n    i32.add\n    local.get $total\n    i32.store\n"
        "    local.get $p\n    i32.const 36\n    i32.add\n    i32.const 1\n    i32.store\n%s  )\n"
        "  (func $_xtc_free (export \"_xtc_free\") (param $blk i32)\n"
        "    (local $sz i32)\n"
        "%s\n"
        "    local.get $blk\n"
        "    i32.const 32\n"
        "    i32.add\n"
        "    i32.load\n"
        "    local.set $sz\n"
        "    ;; poison the magic so a dangling .length / release reads garbage loudly\n"
        "    local.get $blk\n"
        "    i32.const 0\n"
        "    i32.store\n"
        "    global.get $__freed\n"
        "    local.get $sz\n"
        "    i32.add\n"
        "    global.set $__freed\n"
        "    local.get $blk\n"
        "    local.get $sz\n"
        "    call $__xtc_file\n"
        "  )\n",
        " (export \"_xtc_alloc\")",
        _needsSimd ? Wasm32.simdRegHook() : "", _needsSimd ? Wasm32.simdUnregHook() : "");

        if (_needsSimd)
            out.appendFormat(Wasm32.simdRuntime(), rtExp(String.withCString("_xtc_simd_span")).cString());

        if (_needsHeapInfo) {
            out.appendFormat(
            "  (func $_xtc_heap_total_bytes%s (result i32)\n"
            "    memory.size\n    i32.const 16\n    i32.shl\n"
            "    global.get $__heap_base\n    i32.sub\n  )\n"
        "  (func $_xtc_heap_free_bytes%s (result i32)\n"
        "    (local $cur i32) (local $sum i32) (local $i i32) (local $t i32)\n"
        "    memory.size\n"
        "    i32.const 16\n"
        "    i32.shl\n"
        "    global.get $__heap\n"
        "    i32.sub\n"
        "    local.set $sum\n"
        "%s\n"
        "    ;; and every block on the size lists\n"
        "    global.get $__bins\n"
        "    local.tee $t\n"
        "    if\n"
        "      i32.const 0\n"
        "      local.set $i\n"
        "      block $bdone\n"
        "      loop $bins\n"
        "      local.get $i\n"
        "      i32.const 306\n"
        "      i32.ge_u\n"
        "      br_if $bdone\n"
        "      local.get $t\n"
        "      local.get $i\n"
        "      i32.const 2\n"
        "      i32.shl\n"
        "      i32.add\n"
        "      i32.load\n"
        "      local.set $cur\n"
        "      block $ldone\n"
        "      loop $lwalk\n"
        "      local.get $cur\n"
        "      i32.eqz\n"
        "      br_if $ldone\n"
        "      local.get $cur\n"
        "      i32.load\n"
        "      local.get $sum\n"
        "      i32.add\n"
        "      local.set $sum\n"
        "      local.get $cur\n"
        "      i32.load offset=4\n"
        "      local.set $cur\n"
        "      br $lwalk\n"
        "      end\n"
        "      end\n"
        "      local.get $i\n"
        "      i32.const 1\n"
        "      i32.add\n"
        "      local.set $i\n"
        "      br $bins\n"
        "      end\n"
        "      end\n"
        "    end\n"
        "    local.get $sum\n"
        "  )\n"
        "  (func $_xtc_heap_largest%s (result i32)\n"
        "    (local $cur i32) (local $max i32) (local $i i32) (local $t i32)\n"
        "    memory.size\n"
        "    i32.const 16\n"
        "    i32.shl\n"
        "    global.get $__heap\n"
        "    i32.sub\n"
        "    local.set $max\n"
        "%s\n"
        "    ;; and the biggest block on the size lists\n"
        "    global.get $__bins\n"
        "    local.tee $t\n"
        "    if\n"
        "      i32.const 0\n"
        "      local.set $i\n"
        "      block $bdone\n"
        "      loop $bins\n"
        "      local.get $i\n"
        "      i32.const 306\n"
        "      i32.ge_u\n"
        "      br_if $bdone\n"
        "      local.get $t\n"
        "      local.get $i\n"
        "      i32.const 2\n"
        "      i32.shl\n"
        "      i32.add\n"
        "      i32.load\n"
        "      local.set $cur\n"
        "      block $ldone\n"
        "      loop $lwalk\n"
        "      local.get $cur\n"
        "      i32.eqz\n"
        "      br_if $ldone\n"
        "      local.get $cur\n"
        "      i32.load\n"
        "      local.get $max\n"
        "      i32.gt_u\n"
        "      if\n"
        "        local.get $cur\n"
        "        i32.load\n"
        "        local.set $max\n"
        "      end\n"
        "      local.get $cur\n"
        "      i32.load offset=4\n"
        "      local.set $cur\n"
        "      br $lwalk\n"
        "      end\n"
        "      end\n"
        "      local.get $i\n"
        "      i32.const 1\n"
        "      i32.add\n"
        "      local.set $i\n"
        "      br $bins\n"
        "      end\n"
        "      end\n"
        "    end\n"
        "    local.get $max\n"
        "  )\n",
            rtExp(String.withCString("_xtc_heap_total_bytes")).cString(),
            rtExp(String.withCString("_xtc_heap_free_bytes")).cString(),
            // An arena holding no array could be given back (#636): free.
            _needsCa ? "    local.get $sum\n    i32.const 0\n    call $_xtc_ca_idle_bytes\n    i32.add\n    local.set $sum\n" : "",
            rtExp(String.withCString("_xtc_heap_largest")).cString(),
            _needsCa ? "    i32.const 1\n    call $_xtc_ca_idle_bytes\n    local.tee $cur\n    local.get $max\n    i32.gt_u\n    if\n      local.get $cur\n      local.set $max\n    end\n" : "");
        }

        // Forward headers (#636): an instance held inside another, or an
        // element of an array of instances, has an 8-byte header: the
        // distance back to its owner in bytes (i32 at -8) and 0xC000C000
        // where a count is (-4); any count from 0xC0000000 up is a forward. The
        // owner may forward again: a chain. Retain and release through one
        // retain and release the outermost owner. As the reference.
        if (_needsFwd) {
            out.appendFormat(
            "  (func $_xtc_fwd_owner (param $p i32) (result i32)\n"
            "    block $done\n    loop $walk\n"
            "    local.get $p\n    i32.const 4\n    i32.sub\n    i32.load\n"
            "    i32.const 30\n    i32.shr_u\n    i32.const 3\n    i32.ne\n    br_if $done\n"
            "    local.get $p\n    local.get $p\n    i32.const 8\n    i32.sub\n    i32.load\n    i32.sub\n"
            "    local.set $p\n    br $walk\n    end\n    end\n"
            "    local.get $p\n  )\n"
            "  (func $_xtc_fwd_init%s (param $p i32) (param $o i32)\n"
            "    local.get $p\n    i32.const 8\n    i32.sub\n"
            "    local.get $p\n    local.get $o\n    i32.sub\n    i32.store\n"
            "    local.get $p\n    i32.const 4\n    i32.sub\n"
            "    i32.const -1073692672\n    i32.store\n  )\n"
            "  (func $_xtc_fwd_init_n%s (param $f i32) (param $n i64) (param $s i64) (param $o i32)\n"
            "    block $done\n    loop $each\n"
            "    local.get $n\n    i64.eqz\n    br_if $done\n"
            "    local.get $f\n    local.get $o\n    call $_xtc_fwd_init\n"
            "    local.get $f\n    local.get $s\n    i32.wrap_i64\n    i32.add\n    local.set $f\n"
            "    local.get $n\n    i64.const 1\n    i64.sub\n    local.set $n\n"
            "    br $each\n    end\n    end\n  )\n"
            "  (func $_xtc_retain_fwd%s (param $p i32)\n"
            "    local.get $p\n    call $_xtc_fwd_owner\n    call $__xtc_retain\n  )\n"
            "  (func $_xtc_release_fwd%s (param $p i32)\n"
            "    local.get $p\n    call $_xtc_fwd_owner\n    call $__xtc_release\n  )\n",
            rtExp(String.withCString("_xtc_fwd_init")).cString(),
            rtExp(String.withCString("_xtc_fwd_init_n")).cString(),
            rtExp(String.withCString("_xtc_retain_fwd")).cString(),
            rtExp(String.withCString("_xtc_release_fwd")).cString());
        }

        // The count is 32-bit at payload-4, the hosts' 40-byte header (rt.c). It
        // was 16-bit at payload-2 and SATURATED at 65535 (bug 261): an object
        // referenced that often leaked for good, and the 38-byte header put
        // every payload at 2 mod 4, so JS views of module memory read the
        // wrong words (bug 598). 32 bits needs no ceiling, as on the hosts.
        // Aligned at payload-4, it is also what wasm atomics need when wasm32
        // gets threads.
        out.appendFormat(
        "  (func $__xtc_retain%s (param $p i32)\n"
        "    (local $rc i32)\n"
        "%s"
        "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
        "    if\n      return\n    end\n"
        "%s%s"
        "    local.get $p\n    i32.const 4\n    i32.sub\n    i32.load\n"
        "    local.tee $rc\n    i32.eqz\n"
        "    if\n      return\n    end\n"
        "    local.get $p\n    i32.const 4\n    i32.sub\n"
        "    local.get $rc\n    i32.const 1\n    i32.add\n    i32.store\n  )\n",
        rtExp(String.withCString("__xtc_retain")).cString(), caLocal().cString(), caWalk(String.withCString("p")).cString(), fwdWalk().cString());

        out.appendFormat(
        "  (func $__xtc_release%s (param $p i32)\n"
        "    (local $rc i32)\n"
        "%s"
        "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
        "    if\n      return\n    end\n"
        "%s%s"
        "    local.get $p\n    i32.const 4\n    i32.sub\n    i32.load\n"
        "    local.tee $rc\n    i32.eqz\n"
        "    if\n      return\n    end\n"
        "    local.get $p\n    i32.const 4\n    i32.sub\n"
        "    local.get $rc\n    i32.const 1\n    i32.sub\n    i32.store\n"
        "    local.get $rc\n    i32.const 1\n    i32.eq\n"
        "    if\n"
        "      local.get $p\n      call $_xtc_dealloc\n"
        "    end\n  )\n",
        rtExp(String.withCString("__xtc_release")).cString(), caLocal().cString(), caWalk(String.withCString("p")).cString(), fwdWalk().cString());

        out.appendFormat(
        "  (func $_xtc_weak_unregister%s (param $s i32)\n"
        "    (local $pp i32) (local $nx i32)\n"
        "    local.get $s\n    i32.const 8\n    i32.sub\n    i32.load\n    local.tee $pp\n"
        "    i32.eqz\n    if\n      return\n    end\n"
        "    local.get $s\n    i32.const 4\n    i32.sub\n    i32.load\n    local.set $nx\n"
        "    local.get $pp\n    local.get $nx\n    i32.store\n"
        "    local.get $nx\n"
        "    if\n"
        "      local.get $nx\n      i32.const 8\n      i32.sub\n      local.get $pp\n      i32.store\n"
        "    end\n"
        "    local.get $s\n    i32.const 8\n    i32.sub\n    i32.const 0\n    i32.store\n"
        "    local.get $s\n    i32.const 4\n    i32.sub\n    i32.const 0\n    i32.store\n  )\n",
        rtExp(String.withCString("_xtc_weak_unregister")).cString());
        out.appendFormat(
        "  (func $_xtc_weak_register%s (param $s i32) (param $o i32)\n"
        "    (local $nx i32)\n"
        "%s"
        "    local.get $s\n    call $_xtc_weak_unregister\n"
        "    local.get $o\n    i32.eqz\n    if\n      return\n    end\n"
        "%s%s"
        "    local.get $o\n    global.get $__heap_base\n    i32.lt_u\n    if\n      return\n    end\n"
        "    local.get $o\n    i32.const 40\n    i32.sub\n    i32.load\n"
        "    i32.const 1481920322\n    i32.ne\n    if\n      return\n    end\n"
        "    local.get $o\n    i32.const 12\n    i32.sub\n    i32.load\n    local.set $nx\n"
        "    local.get $s\n    i32.const 8\n    i32.sub\n"
        "    local.get $o\n    i32.const 12\n    i32.sub\n    i32.store\n"
        "    local.get $s\n    i32.const 4\n    i32.sub\n    local.get $nx\n    i32.store\n"
        "    local.get $nx\n"
        "    if\n"
        "      local.get $nx\n      i32.const 8\n      i32.sub\n"
        "      local.get $s\n      i32.const 4\n      i32.sub\n      i32.store\n"
        "    end\n"
        "    local.get $o\n    i32.const 12\n    i32.sub\n    local.get $s\n    i32.store\n  )\n",
        rtExp(String.withCString("_xtc_weak_register")).cString(), caLocal().cString(),
        // An element (#636) registers on its array's list, and an inner
        // instance on its owner's.
        caWalk(String.withCString("o")).cString(),
        _needsFwd ? "    local.get $o\n    call $_xtc_fwd_owner\n    local.set $o\n" : "");
        out.appendCString(
        "  (func $_xtc_weak_load (param $s i32) (result i32)\n"
        "    local.get $s\n    i32.load\n  )\n"
        "  (func $_xtc_weak_zero_for (param $o i32)\n"
        "    (local $s i32) (local $nx i32)\n"
        "    local.get $o\n    i32.const 12\n    i32.sub\n    i32.load\n    local.set $s\n"
        "    block $done\n    loop $w\n"
        "    local.get $s\n    i32.eqz\n    br_if $done\n"
        "    local.get $s\n    i32.const 4\n    i32.sub\n    i32.load\n    local.set $nx\n"
        "    local.get $s\n    i32.const 0\n    i32.store\n"
        "    local.get $s\n    i32.const 8\n    i32.sub\n    i32.const 0\n    i32.store\n"
        "    local.get $s\n    i32.const 4\n    i32.sub\n    i32.const 0\n    i32.store\n"
        "    local.get $nx\n    local.set $s\n"
        "    br $w\n    end\n    end\n"
        "    local.get $o\n    i32.const 12\n    i32.sub\n    i32.const 0\n    i32.store\n  )\n");

        out.appendFormat(
        "  (func $_xtc_dealloc%s (param $o i32)\n"
        "    (local $base i32) (local $stride i32) (local $count i32) (local $d i32)\n"
        "    (local $q i32) (local $i i32)\n"
        "    local.get $o\n    call $_xtc_weak_zero_for\n"
        "    local.get $o\n    i32.const 40\n    i32.sub\n    local.set $base\n"
        "    local.get $base\n    i32.const 4\n    i32.add\n    i32.load\n    local.set $stride\n"
        "    local.get $base\n    i32.const 12\n    i32.add\n    i32.load\n    local.set $count\n"
        "    local.get $base\n    i32.const 20\n    i32.add\n    i32.load\n    local.set $d\n"
        "    local.get $d\n"
        "    if\n"
        "      local.get $o\n      i32.const 4\n      i32.sub\n"
        "      i32.const -2147483648\n      i32.store\n"
        "      local.get $o\n      local.set $q\n"
        "      i32.const 0\n      local.set $i\n"
        "      block $done\n      loop $each\n"
        "      local.get $i\n      local.get $count\n      i32.ge_u\n      br_if $done\n",
        rtExp(String.withCString("_xtc_dealloc")).cString());
        out.appendFormat(
        "      local.get $q\n      local.get $d\n      call_indirect (type $%s)\n",
        deallocTy.cString());
        out.appendCString(
        "      local.get $q\n      local.get $stride\n      i32.add\n      local.set $q\n"
        "      local.get $i\n      i32.const 1\n      i32.add\n      local.set $i\n"
        "      br $each\n      end\n      end\n"
        "    end\n");
        // An arena block goes back to the arena (#636).
        if (_needsCa)
            out.appendCString("    local.get $base\n    call $_xtc_classarray_free\n    if\n      return\n    end\n");
        out.appendCString(
        "    local.get $base\n    call $_xtc_free\n  )\n");

        if (hasSuffix(String.withCString("__count__"))) {
            out.appendFormat(
            "  (func $_xtc_count%s (param $p i32) (result i32)\n"
            "    local.get $p\n    global.get $__heap_base\n    i32.lt_u\n"
            "    if\n      i32.const 0\n      return\n    end\n"
            "    local.get $p\n    i32.const 28\n    i32.sub\n    i32.load\n  )\n",
            rtExp(String.withCString("_xtc_count")).cString());
        }
        // A heap array's element-dealloc slot (#1605), at payload-20: read
        // and set for a library, which does not read the header itself. As
        // the reference.
        if (hasSuffix(String.withCString("__dslot__"))) {
            out.appendFormat(
            "  (func $_xtc_dealloc_get%s (param $p i32) (result i32)\n"
            "    local.get $p\n    i32.const 20\n    i32.sub\n    i32.load\n  )\n"
            "  (func $_xtc_dealloc_set%s (param $p i32) (param $f i32)\n"
            "    local.get $p\n    i32.const 20\n    i32.sub\n    local.get $f\n    i32.store\n  )\n"
            // …and the block's usable size (#1957): its count (payload-28)
            // times its element size (payload-36). As the reference.
            "  (func $_xtc_alloc_usable%s (param $p i32) (result i32)\n"
            "    local.get $p\n    i32.const 28\n    i32.sub\n    i32.load\n"
            "    local.get $p\n    i32.const 36\n    i32.sub\n    i32.load\n    i32.mul\n  )\n",
            rtExp(String.withCString("_xtc_dealloc_get")).cString(), rtExp(String.withCString("_xtc_dealloc_set")).cString(),
            rtExp(String.withCString("_xtc_alloc_usable")).cString());
        }
        Array* sfx = Wasm32.sorted(_newSuffixes);
        for (u32 i = (u32)0; i < sfx.count(); i = i + (u32)1) {
            String* suffix = (String*)sfx.get(i);
            if (suffix.equals(String.withCString("__count__")) || suffix.equals(String.withCString("__dslot__"))) continue;
            u32 w = Wasm32.newWidth(suffix);
            if (w != (u32)0) {
                out.appendFormat(
                "  (func $_xtc_new_%s (param $n i32) (result i32)\n", suffix.cString());
                out.appendFormat(
                "    local.get $n\n    i32.const %lu\n    i32.const 0\n    call $_xtc_alloc\n  )\n",
                w);
            } else {
                String* dn = String.withString(suffix);
                dn.appendCString("$dealloc");
                Number* de = (Number*)_fnTableIndex.get((Hashable*)dn);
                if (de == 0 && _linkLibs) {
                    // `new C[N]` of an IMPORTED class: the descriptor is the
                    // library method's slot in the app's table.
                    IRSymbol* ext = symbolNamed(dn);
                    if (ext != 0 && ext.isFunc())
                        de = Number.with(ensureImportedFnSlot(ext));
                }
                out.appendFormat(
                "  (func $_xtc_new_%s (param $c i32) (param $s i32) (result i32)\n",
                suffix.cString());
                out.appendFormat(
                "    local.get $c\n    local.get $s\n    i32.const %lu\n    call $_xtc_alloc\n  )\n",
                de == 0 ? (u32)0 : de.asU32());
            }
        }
    }

    // The primitive-suffix widths of the _xtc_new_<T> family; 0 = a class.
    static u32 newWidth(String* s)
    {
        if (s.equals(String.withCString("u8")) || s.equals(String.withCString("i8"))
         || s.equals(String.withCString("bool"))) return (u32)1;
        if (s.equals(String.withCString("u16")) || s.equals(String.withCString("i16")))
            return (u32)2;
        if (s.equals(String.withCString("u32")) || s.equals(String.withCString("i32"))
         || s.equals(String.withCString("float")) || s.equals(String.withCString("pointer"))
         || s.equals(String.withCString("string"))) return (u32)4;
        if (s.equals(String.withCString("u64")) || s.equals(String.withCString("i64"))
         || s.equals(String.withCString("double"))) return (u32)8;
        return (u32)0;
    }
}
