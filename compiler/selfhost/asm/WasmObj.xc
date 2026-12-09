// WasmObj.xc — a wasm32 relocatable object as clang writes it, read (#1092).
//
// A C file built for wasm32 leaves clang a half to compile (what xcc does not
// read, and the globals), and clang writes it as a relocatable object: a wasm
// module with a `linking` section (its symbol table and data segments) and
// `reloc.CODE` / `reloc.DATA` sections naming each place a function index, a
// data address, a table slot, a type or a global must be filled in. xcc's
// wasm32 back end takes the object into the program it emits, as text, so
// this reader keeps every part of it with its position: the decoder that
// turns code into that text (WasmObjText) looks a relocation up by the byte
// offset of the immediate it covers.
//
// Only what clang's -mcpu=mvp output holds is read: no tables or globals of
// the object's own beyond the imported __stack_pointer, and no tags. Its
// element segment lists the functions whose address is taken; their table
// slots are the back end's to give, so only the list is kept.

#import "Foundation.xc"

#import "WasmObjDefs.xc"

// A function type: its parameter and result value types (0x7F i32, 0x7E
// i64, 0x7D f32, 0x7C f64).
class WasmObjType
    {
    Array* params;   // Number@
    Array* results;  // Number@
    void init(void)
        {
        params = new Array();
        results = new Array();
        }
    }

// An import: a function (with its type), the linear memory, the function
// table, or a global (__stack_pointer).
class WasmObjImport
    {
    String* module;
    String* field;
    u32 kind;        // 0 function, 1 table, 2 memory, 3 global
    u32 type;        // a function's type index
    }

// A global the object defines: its value type, mutability and initial value.
class WasmObjGlobal
    {
    u32 type;
    bool mutable;
    i64 init;
    }

// A defined function: its type, and its body's bytes [start, end) in the
// object, from the first local declaration to the closing `end`.
class WasmObjFunc
    {
    u32 type;
    u32 start;
    u32 end;
    }

// A data segment: its bytes [start, start + len) in the object, its offset
// as written (clang lays segments out from 0), and the linking section's
// name, alignment (a power of two) and flags.
class WasmObjSeg
    {
    u32 start;
    u32 len;
    u32 offset;
    String* name;
    u32 align;
    u32 flags;
    }

// A symbol from the linking section's symbol table.
class WasmObjSym
    {
    u32 kind;
    u32 flags;
    u32 index;       // function, global or table index (FUNCTION, GLOBAL, TABLE)
    String* name;    // 0 for an import whose name is its import's
    u32 seg;         // DATA, defined: the segment
    u32 off;         // and the offset in it
    u32 size;
    bool defined(void)
        {
        return (flags & (u32)WOBJ_FLAG_UNDEFINED) == (u32)0;
        }
    bool local(void)
        {
        return (flags & (u32)WOBJ_FLAG_LOCAL) != (u32)0;
        }
    bool weak(void)
        {
        return (flags & (u32)WOBJ_FLAG_WEAK) != (u32)0;
        }
    }

// A relocation: its type, the byte offset in the object of the immediate it
// covers, the symbol (or, for a type index, the type) and an addend.
class WasmObjReloc
    {
    u32 type;
    u32 at;          // absolute offset in the object
    u32 index;
    i32 addend;
    }

class WasmObj
    {
    u8* _p;
    Data* _data;     // held: _p points into it, and the object outlives the caller's copy
    u32 _n;
    u32 _pos;
    String* _why;
    Array* _types;       // WasmObjType@
    Array* _imports;     // WasmObjImport@
    u32 _importFuncs;    // the imported functions come first in the index space
    u32 _importGlobals;
    Array* _funcs;       // WasmObjFunc@, defined, in index order after the imports
    Array* _segs;        // WasmObjSeg@
    Array* _syms;        // WasmObjSym@
    Array* _initFuncs;   // Number@ symbol indices, in priority order
    Map* _relocAt;       // Number(absolute offset) -> WasmObjReloc
    Array* _dataRelocs;  // WasmObjReloc@
    Array* _sections;    // Number@ each section's payload start, by section index
    Array* _tableFuncs;  // Number@ function indices the element segment puts in the table

    void init(void)
        {
        _types = new Array();
        _imports = new Array();
        _funcs = new Array();
        _segs = new Array();
        _syms = new Array();
        _initFuncs = new Array();
        _relocAt = new Map();
        _dataRelocs = new Array();
        _sections = new Array();
        _tableFuncs = new Array();
        }

    u8* bytes(void) { return _p; }
    u32 length(void) { return _n; }
    String* why(void) { return _why; }
    Array* types(void) { return _types; }
    Array* imports(void) { return _imports; }
    Array* _globals;     // WasmObjGlobal@: the object's own globals, after the imported ones
    Array* globals(void) { if (_globals == (Array*)0) _globals = new Array(); return _globals; }

    // The global section: each global's type, mutability and constant
    // initial value (wasi-libc's threads build has one, #1235).
    void readGlobals(void)
        {
        u32 c = uleb();
        for (u32 i = (u32)0; i < c && _why == (String*)0; i = i + (u32)1)
            {
            WasmObjGlobal* g = new WasmObjGlobal();
            g.type = u8At();
            g.mutable = u8At() != (u32)0;
            u32 op = u8At();
            if (op == (u32)$41) g.init = sleb();
            else if (op == (u32)$42) g.init = sleb();
            else { fail("a global whose initial value is not a constant"); return; }
            if (u8At() != (u32)$0B) { fail("a global's initial value runs on"); return; }
            globals().add((Object*)g);
            }
        }
    u32 importFuncs(void) { return _importFuncs; }
    u32 importGlobals(void) { return _importGlobals; }
    Array* funcs(void) { return _funcs; }
    Array* segs(void) { return _segs; }
    Array* syms(void) { return _syms; }
    Array* initFuncs(void) { return _initFuncs; }
    Array* dataRelocs(void) { return _dataRelocs; }
    Array* tableFuncs(void) { return _tableFuncs; }

    // The relocation covering the immediate at absolute offset `at`, or 0.
    WasmObjReloc* relocAt(u32 at)
        {
        return (WasmObjReloc*)_relocAt.get((Hashable*)Number.withU32(at));
        }

    // ── the byte cursor ──────────────────────────────────────────────────
    bool fail(string why)
        {
        if (_why == (String*)0)
            _why = String.withFormat("%s (at byte %u)", why, _pos);
        return false;
        }

    u32 u8At(void)
        {
        if (_pos >= _n)
            {
            fail("the object ends early");
            return (u32)0;
            }
        u32 b = (u32)_p[_pos];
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
            if ((b & (u32)$80) == (u32)0 || _why != (String*)0)
                return r;
            shift = shift + (u32)7;
            if (shift > (u32)28)
                {
                fail("a LEB128 is too long");
                return r;
                }
            }
        return r;
        }

    i32 sleb(void)
        {
        i32 r = (i32)0;
        u32 shift = (u32)0;
        u32 b = (u32)0;
        while (true)
            {
            b = u8At();
            r = r | (i32)((b & (u32)$7F) << shift);
            shift = shift + (u32)7;
            if ((b & (u32)$80) == (u32)0 || _why != (String*)0)
                break;
            }
        if (shift < (u32)32 && (b & (u32)$40) != (u32)0)
            r = r | (i32)((u32)$FFFFFFFF << shift);
        return r;
        }

    String* name(void)
        {
        u32 len = uleb();
        if (_pos + len > _n)
            {
            fail("a name runs past the end");
            return String.withCString("");
            }
        String* s = String.withBytes(_p + _pos, len);
        _pos = _pos + len;
        return s;
        }

    void limits(void)
        {
        u32 f = u8At();
        uleb();
        if ((f & (u32)1) != (u32)0)
            uleb();
        }

    // ── the object ───────────────────────────────────────────────────────
    // A finished module's imports alone (a wasm32 library, #1234): its type
    // and import sections read, every other section skipped.
    bool parseImports(Data* d)
        {
        _data = d;
        _p = d.bytes();
        _n = d.length();
        if (_n < (u32)8 || _p[0] != (u8)0 || _p[1] != (u8)'a' || _p[2] != (u8)'s' || _p[3] != (u8)'m')
            return fail("not a wasm module");
        _pos = (u32)8;
        while (_pos < _n && _why == (String*)0)
            {
            u32 id = u8At();
            u32 size = uleb();
            u32 end = _pos + size;
            if (end > _n)
                return fail("a section runs past the end");
            if (id == (u32)1)
                readTypes();
            else if (id == (u32)2)
                readImports();
            _pos = end;
            }
        return _why == (String*)0;
        }

    bool parse(Data* d)
        {
        _data = d;
        _p = d.bytes();
        _n = d.length();
        _pos = (u32)0;
        if (_n < (u32)8 || _p[0] != (u8)0 || _p[1] != (u8)'a' || _p[2] != (u8)'s' || _p[3] != (u8)'m')
            return fail("not a wasm object");
        if (_p[4] != (u8)1)
            return fail("not wasm version 1");
        _pos = (u32)8;
        u32 codeIndex = (u32)$FFFFFFFF;
        u32 dataIndex = (u32)$FFFFFFFF;
        Array* fnTypes = new Array();
        while (_pos < _n && _why == (String*)0)
            {
            u32 id = u8At();
            u32 size = uleb();
            u32 start = _pos;
            u32 end = start + size;
            if (end > _n)
                return fail("a section runs past the end");
            _sections.add((Object*)Number.withU32(start));
            if (id == (u32)1)
                readTypes();
            else if (id == (u32)2)
                readImports();
            else if (id == (u32)3)
                {
                u32 c = uleb();
                for (u32 i = (u32)0; i < c; i = i + (u32)1)
                    fnTypes.add((Object*)Number.withU32(uleb()));
                }
            else if (id == (u32)10)
                {
                codeIndex = _sections.count() - (u32)1;
                readCode(fnTypes);
                }
            else if (id == (u32)11)
                {
                dataIndex = _sections.count() - (u32)1;
                readData();
                }
            else if (id == (u32)0)
                {
                String* nm = name();
                if (nm.equals(String.withCString("linking")))
                    readLinking(end);
                else if (nm.hasPrefix(String.withCString("reloc.")))
                    readRelocs(end);
                }
            else if (id == (u32)9)
                readElems();
            else if (id == (u32)6)
                readGlobals();
            _pos = end;
            }
        if (_why != (String*)0)
            return false;
        return true;
        }

    void readTypes(void)
        {
        u32 c = uleb();
        for (u32 i = (u32)0; i < c && _why == (String*)0; i = i + (u32)1)
            {
            if (u8At() != (u32)$60)
                {
                fail("a type is not a function type");
                return;
                }
            WasmObjType* t = new WasmObjType();
            u32 np = uleb();
            for (u32 k = (u32)0; k < np; k = k + (u32)1)
                t.params.add((Object*)Number.withU32(u8At()));
            u32 nr = uleb();
            for (u32 k = (u32)0; k < nr; k = k + (u32)1)
                t.results.add((Object*)Number.withU32(u8At()));
            _types.add((Object*)t);
            }
        }

    void readImports(void)
        {
        u32 c = uleb();
        for (u32 i = (u32)0; i < c && _why == (String*)0; i = i + (u32)1)
            {
            WasmObjImport* im = new WasmObjImport();
            im.module = name();
            im.field = name();
            im.kind = u8At();
            if (im.kind == (u32)0)
                {
                im.type = uleb();
                _importFuncs = _importFuncs + (u32)1;
                }
            else if (im.kind == (u32)1)
                {
                u8At();
                limits();
                }
            else if (im.kind == (u32)2)
                limits();
            else if (im.kind == (u32)3)
                {
                u8At();
                u8At();
                _importGlobals = _importGlobals + (u32)1;
                }
            else
                {
                fail("an import of an unknown kind");
                return;
                }
            _imports.add((Object*)im);
            }
        }

    void readCode(Array* fnTypes)
        {
        u32 c = uleb();
        if (c != fnTypes.count())
            {
            fail("the code section's count is not the function section's");
            return;
            }
        for (u32 i = (u32)0; i < c && _why == (String*)0; i = i + (u32)1)
            {
            u32 size = uleb();
            WasmObjFunc* f = new WasmObjFunc();
            f.type = ((Number*)fnTypes.get(i)).asU32();
            f.start = _pos;
            f.end = _pos + size;
            _funcs.add((Object*)f);
            _pos = f.end;
            }
        }

    void readElems(void)
        {
        u32 c = uleb();
        for (u32 i = (u32)0; i < c && _why == (String*)0; i = i + (u32)1)
            {
            if (uleb() != (u32)0 || u8At() != (u32)$41)
                {
                fail("an element segment other than table 0's active one");
                return;
                }
            sleb();
            if (u8At() != (u32)$0B)
                {
                fail("an element segment's offset does not end");
                return;
                }
            u32 k = uleb();
            for (u32 j = (u32)0; j < k; j = j + (u32)1)
                _tableFuncs.add((Object*)Number.withU32(uleb()));
            }
        }

    void readData(void)
        {
        u32 c = uleb();
        for (u32 i = (u32)0; i < c && _why == (String*)0; i = i + (u32)1)
            {
            u32 flags = uleb();
            WasmObjSeg* s = new WasmObjSeg();
            if (flags == (u32)0)
                {
                // active, memory 0, offset `i32.const N end`
                if (u8At() != (u32)$41)
                    {
                    fail("a data segment's offset is not an i32.const");
                    return;
                    }
                s.offset = (u32)sleb();
                if (u8At() != (u32)$0B)
                    {
                    fail("a data segment's offset does not end");
                    return;
                    }
                }
            else
                {
                fail("a passive or other-memory data segment");
                return;
                }
            s.len = uleb();
            s.start = _pos;
            s.align = (u32)1;
            _pos = _pos + s.len;
            _segs.add((Object*)s);
            }
        }

    void readLinking(u32 end)
        {
        u32 version = uleb();
        if (version != (u32)2)
            {
            fail("a linking section of another version");
            return;
            }
        while (_pos < end && _why == (String*)0)
            {
            u32 kind = u8At();
            u32 len = uleb();
            u32 sub = _pos + len;
            if (kind == (u32)5)
                {
                u32 c = uleb();
                for (u32 i = (u32)0; i < c && i < _segs.count(); i = i + (u32)1)
                    {
                    WasmObjSeg* s = (WasmObjSeg*)_segs.get(i);
                    s.name = name();
                    s.align = (u32)1 << uleb();
                    s.flags = uleb();
                    }
                }
            else if (kind == (u32)6)
                {
                u32 c = uleb();
                for (u32 i = (u32)0; i < c; i = i + (u32)1)
                    {
                    uleb();   // priority: clang writes them in order
                    _initFuncs.add((Object*)Number.withU32(uleb()));
                    }
                }
            else if (kind == (u32)8)
                readSymbols();
            _pos = sub;
            }
        }

    void readSymbols(void)
        {
        u32 c = uleb();
        for (u32 i = (u32)0; i < c && _why == (String*)0; i = i + (u32)1)
            {
            WasmObjSym* s = new WasmObjSym();
            s.kind = u8At();
            s.flags = uleb();
            if (s.kind == (u32)WOBJ_SYM_FUNCTION || s.kind == (u32)WOBJ_SYM_GLOBAL || s.kind == (u32)WOBJ_SYM_TABLE)
                {
                s.index = uleb();
                if (s.defined() || (s.flags & (u32)WOBJ_FLAG_EXPLICIT_NAME) != (u32)0)
                    s.name = name();
                }
            else if (s.kind == (u32)WOBJ_SYM_DATA)
                {
                s.name = name();
                if (s.defined())
                    {
                    s.seg = uleb();
                    s.off = uleb();
                    s.size = uleb();
                    }
                }
            else if (s.kind == (u32)WOBJ_SYM_SECTION)
                s.index = uleb();
            else
                {
                fail("a symbol of an unknown kind");
                return;
                }
            _syms.add((Object*)s);
            }
        }

    void readRelocs(u32 end)
        {
        u32 sec = uleb();
        if (sec >= _sections.count())
            {
            fail("a relocation section names a later section");
            return;
            }
        u32 base = ((Number*)_sections.get(sec)).asU32();
        u32 c = uleb();
        for (u32 i = (u32)0; i < c && _why == (String*)0; i = i + (u32)1)
            {
            WasmObjReloc* r = new WasmObjReloc();
            r.type = u8At();
            r.at = base + uleb();
            r.index = uleb();
            if (WasmObj.hasAddend(r.type))
                r.addend = sleb();
            _relocAt.set((Hashable*)Number.withU32(r.at), (Object*)r);
            _dataRelocs.add((Object*)r);
            }
        }

    // Whether a relocation of `type` has an addend (LLVM's relocTypeHasAddend):
    // the memory addresses, relative and TLS ones included, and the
    // function and section offsets. A type missing here misreads every entry
    // after it (a TLS address in wasi-libc's threads build, #1235).
    static bool hasAddend(u32 type)
        {
        return type == (u32)3 || type == (u32)4 || type == (u32)5            // MEMORY_ADDR_LEB, _SLEB, _I32
            || type == (u32)8 || type == (u32)9                              // FUNCTION_OFFSET_I32, SECTION_OFFSET_I32
            || type == (u32)11                                               // MEMORY_ADDR_REL_SLEB
            || type == (u32)14 || type == (u32)15 || type == (u32)16         // MEMORY_ADDR_LEB64, _SLEB64, _I64
            || type == (u32)17                                               // MEMORY_ADDR_REL_SLEB64
            || type == (u32)21 || type == (u32)22                            // MEMORY_ADDR_TLS_SLEB, FUNCTION_OFFSET_I64
            || type == (u32)23 || type == (u32)25;                           // MEMORY_ADDR_LOCREL_I32, MEMORY_ADDR_TLS_SLEB64
        }

    // A symbol's name, or for an import named by its import, the import's field.
    String* symName(WasmObjSym* s)
        {
        if (s.name != (String*)0)
            return s.name;
        if (s.kind == (u32)WOBJ_SYM_FUNCTION || s.kind == (u32)WOBJ_SYM_GLOBAL)
            {
            u32 want = s.index;
            u32 seen = (u32)0;
            u32 kind = s.kind == (u32)WOBJ_SYM_FUNCTION ? (u32)0 : (u32)3;
            for (u32 i = (u32)0; i < _imports.count(); i = i + (u32)1)
                {
                WasmObjImport* im = (WasmObjImport*)_imports.get(i);
                if (im.kind != kind)
                    continue;
                if (seen == want)
                    return im.field;
                seen = seen + (u32)1;
                }
            }
        return String.withCString("?");
        }
    }
