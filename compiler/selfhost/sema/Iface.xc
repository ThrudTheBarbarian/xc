// Iface.xc — the .xtc.iface importer, ported (separate-compilation stage 3).
// =========================================================================
//
// The interface a module leaves beside its object (`xcc -c` writes
// `<out>.xtc.iface`) is a JSON record of its classes, protocols, functions,
// globals and slot numbering. The reference driver reconstructs typed
// declarations from it (XTInterfaceImporter) so a client compiles against the
// module WITHOUT its source; this is the port of that reader, and what makes
// a category on an external class exist in the self-hosted compiler at all —
// the mirror the design doc said was missing.
//
// SCOPE: the side-file flow only. A `.dylib`/`.so` carries the same JSON in a
// Mach-O/ELF section; the port has no binary readers, so those imports are
// refused loudly by the caller (xtfe) rather than silently dropped.
//
// The JSON here is NSJSONSerialization's output — objects, arrays, strings,
// numbers, true/false — so the parser below speaks exactly that much JSON
// and nothing more.

#import "Foundation.xc"
#import <Node>
#import "NodeDefs.xc"
#import "Files.xc"
#import "Process.xc"
#import <ElfRead>

bool gIfaceNeedsV2;

// ── A minimal JSON DOM ──────────────────────────────────────────────────
// Kinds: 0 null, 1 bool, 2 number, 3 string, 4 array, 5 object.
class JsonVal
    {
    u8 _kind;
    bool _b;
    i64 _n;
    String* _s;
    Array* _items; // array: of JsonVal@ · object: parallel with _keys
    Array* _keys;  // object member names, in file order

    void init(void)
        {
        _kind = (u8)0;
        }

    u8 kind(void)
        {
        return _kind;
        }
    bool asBool(void)
        {
        return _b;
        }
    i64 asNum(void)
        {
        return _n;
        }
    String* asStr(void)
        {
        return _s;
        }
    u32 count(void)
        {
        return _items == 0 ? (u32)0 : _items.count();
        }
    JsonVal* at(u32 i)
        {
        return (JsonVal*)_items.get(i);
        }

    // An object's member names, in file order; empty for anything else.
    Array* keys(void)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; _keys != 0 && i < _keys.count(); i = i + (u32)1)
            out.add(_keys.get(i));
        return out;
        }

    // An object without the member `name`, every one of that name.
    void removeMember(u8* name)
        {
        if (_keys == 0)
            return;
        String* want = String.withCString(name);
        Array* keys = new Array();
        Array* items = new Array();
        for (u32 i = (u32)0; i < _keys.count(); i = i + (u32)1)
            if (!((String*)_keys.get(i)).equals(want))
                {
                keys.add(_keys.get(i));
                items.add(_items.get(i));
                }
        _keys = keys;
        _items = items;
        }

    JsonVal* member(u8* name)
        {
        if (_keys == 0)
            return (JsonVal*)0;
        String* want = String.withCString(name);
        for (u32 i = (u32)0; i < _keys.count(); i = i + (u32)1)
            if (((String*)_keys.get(i)).equals(want))
                return (JsonVal*)_items.get(i);
        return (JsonVal*)0;
        }
    String* memberStr(u8* name)
        {
        JsonVal* v = member(name);
        return (v == 0 || v._kind != (u8)3) ? (String*)0 : v._s;
        }
    bool memberBool(u8* name)
        {
        JsonVal* v = member(name);
        return v != 0 && v._kind == (u8)1 && v._b;
        }

    static JsonVal* withKind(u8 k)
        {
        JsonVal* v = new JsonVal();
        v._kind = k;
        if (k == (u8)4 || k == (u8)5)
            v._items = new Array();
        if (k == (u8)5)
            v._keys = new Array();
        return v;
        }

    // The interface as CANONICAL JSON: no whitespace, object keys sorted by
    // their bytes, `/` unescaped, a control byte as `\n`, `\t`, `\r` or
    // `\u00XX`. The text is embedded in every library, so it is part of the
    // binary, and the reference writes the same bytes
    // (`XTInterfaceSerializer`'s `appendCanonicalJSON`). Text that does not
    // parse comes back unchanged.
    static String* canonical(String* json)
        {
        JsonVal* v = JsonParser.parse(json);
        if (v == (JsonVal*)0)
            return json;
        String* out = new String();
        v.write(out);
        return out;
        }

    static void writeStr(String* out, String* s)
        {
        out.appendByte((u8)'"');
        for (u32 i = (u32)0; s != (String*)0 && i < s.byteLength(); i = i + (u32)1)
            {
            u8 c = s.byteAt(i);
            if (c == (u8)'"' || c == (u8)92)
                {
                out.appendByte((u8)92);
                out.appendByte(c);
                }
            else if (c == (u8)10)
                out.appendCString("\\n");
            else if (c == (u8)9)
                out.appendCString("\\t");
            else if (c == (u8)13)
                out.appendCString("\\r");
            else if (c < (u8)32)
                {
                out.appendCString("\\u00");
                out.appendByte((u8)'0' + (c >> (u8)4));
                u8 lo = c & (u8)15;
                out.appendByte(lo < (u8)10 ? (u8)'0' + lo : (u8)'a' + lo - (u8)10);
                }
            else
                out.appendByte(c);
            }
        out.appendByte((u8)'"');
        }

    void write(String* out)
        {
        if (_kind == (u8)5)
            {
            // Member order by key bytes: an insertion sort over the indices,
            // stable, so a repeated key keeps its file order.
            Array* order = new Array();
            for (u32 i = (u32)0; i < _keys.count(); i = i + (u32)1)
                {
                String* k = (String*)_keys.get(i);
                u32 j = order.count();
                order.add((Object*)Number.withU32(i));
                while (j > (u32)0)
                    {
                    u32 pj = ((Number*)order.get(j - (u32)1)).asU32();
                    if (((String*)_keys.get(pj)).compare(k) <= (i8)0)
                        break;
                    order.set(j, order.get(j - (u32)1));
                    j = j - (u32)1;
                    }
                order.set(j, (Object*)Number.withU32(i));
                }
            out.appendByte((u8)'{');
            for (u32 i = (u32)0; i < order.count(); i = i + (u32)1)
                {
                u32 k = ((Number*)order.get(i)).asU32();
                if (i > (u32)0)
                    out.appendByte((u8)',');
                JsonVal.writeStr(out, (String*)_keys.get(k));
                out.appendByte((u8)':');
                ((JsonVal*)_items.get(k)).write(out);
                }
            out.appendByte((u8)'}');
            }
        else if (_kind == (u8)4)
            {
            out.appendByte((u8)'[');
            for (u32 i = (u32)0; i < _items.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    out.appendByte((u8)',');
                ((JsonVal*)_items.get(i)).write(out);
                }
            out.appendByte((u8)']');
            }
        else if (_kind == (u8)3)
            JsonVal.writeStr(out, _s);
        else if (_kind == (u8)2)
            out.appendFormat("%lld", _n);
        else if (_kind == (u8)1)
            out.appendCString(_b ? "true" : "false");
        else
            out.appendCString("null");
        }
    }

    class JsonParser
    {
    String* _src;
    u32 _pos;
    bool _failed;

    void init(void)
        {
        _pos = (u32)0;
        _failed = false;
        }

    static JsonVal* parse(String* text)
        {
        JsonParser* p = new JsonParser();
        p._src = text;
        p.skipWs();
        JsonVal* v = p.value();
        return p._failed ? (JsonVal*)0 : v;
        }

    u8 peek(void)
        {
        return _pos < _src.byteLength() ? _src.byteAt(_pos) : (u8)0;
        }
    u8 take(void)
        {
        u8 c = peek();
        _pos = _pos + (u32)1;
        return c;
        }
    void skipWs(void)
        {
        while (_pos < _src.byteLength())
            {
            u8 c = _src.byteAt(_pos);
            if (c != (u8)' ' && c != (u8)9 && c != (u8)10 && c != (u8)13)
                return;
            _pos = _pos + (u32)1;
            }
        }

    JsonVal* value(void)
        {
        skipWs();
        u8 c = peek();
        if (c == (u8)'{')
            return object();
        if (c == (u8)'[')
            return array();
        if (c == (u8)'"')
            {
            JsonVal* v = JsonVal.withKind((u8)3);
            v._s = str();
            return v;
            }
        if (c == (u8)'t')
            {
            skipWord((u32)4);
            JsonVal* v = JsonVal.withKind((u8)1);
            v._b = true;
            return v;
            }
        if (c == (u8)'f')
            {
            skipWord((u32)5);
            JsonVal* v = JsonVal.withKind((u8)1);
            v._b = false;
            return v;
            }
        if (c == (u8)'n')
            {
            skipWord((u32)4);
            return JsonVal.withKind((u8)0);
            }
        return number();
        }

    void skipWord(u32 n)
        {
        _pos = _pos + n;
        }

    JsonVal* object(void)
        {
        take(); // '{'
        JsonVal* o = JsonVal.withKind((u8)5);
        skipWs();
        if (peek() == (u8)'}')
            {
            take();
            return o;
            }
        while (!_failed)
            {
            skipWs();
            String* k = str();
            skipWs();
            if (take() != (u8)':')
                {
                _failed = true;
                return o;
                }
            JsonVal* v = value();
            o._keys.add((Object*)k);
            o._items.add((Object*)v);
            skipWs();
            u8 c = take();
            if (c == (u8)'}')
                return o;
            if (c != (u8)',')
                {
                _failed = true;
                return o;
                }
            }
        return o;
        }

    JsonVal* array(void)
        {
        take(); // '['
        JsonVal* a = JsonVal.withKind((u8)4);
        skipWs();
        if (peek() == (u8)']')
            {
            take();
            return a;
            }
        while (!_failed)
            {
            JsonVal* v = value();
            a._items.add((Object*)v);
            skipWs();
            u8 c = take();
            if (c == (u8)']')
                return a;
            if (c != (u8)',')
                {
                _failed = true;
                return a;
                }
            }
        return a;
        }

    String* str(void)
        {
        if (take() != (u8)'"')
            {
            _failed = true;
            return String.withCString("");
            }
        String* out = String.withCString("");
        while (_pos < _src.byteLength())
            {
            u8 c = take();
            if (c == (u8)'"')
                return out;
            // '\'
            if (c == (u8)92)
                {
                u8 e = take();
                if (e == (u8)'n')
                    out.appendByte((u8)10);
                else if (e == (u8)'t')
                    out.appendByte((u8)9);
                else if (e == (u8)'r')
                    out.appendByte((u8)13);
                // \uXXXX — ASCII range only
                else if (e == (u8)'u')
                    {
                    u32 v = (u32)0;
                    for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
                        {
                        u8 h = take();
                        u32 d = (u32)0;
                        if (h >= (u8)'0' && h <= (u8)'9')
                            d = (u32)(h - (u8)'0');
                        else if (h >= (u8)'a' && h <= (u8)'f')
                            d = (u32)(h - (u8)'a') + (u32)10;
                        else if (h >= (u8)'A' && h <= (u8)'F')
                            d = (u32)(h - (u8)'A') + (u32)10;
                        v = v * (u32)16 + d;
                        }
                    out.appendByte((u8)v);
                    }
                else
                    out.appendByte(e); // \" \\ \/ literal
                continue;
                }
            out.appendByte(c);
            }
        _failed = true;
        return out;
        }

    JsonVal* number(void)
        {
        JsonVal* v = JsonVal.withKind((u8)2);
        bool neg = false;
        if (peek() == (u8)'-')
            {
            take();
            neg = true;
            }
        i64 n = (i64)0;
        while (peek() >= (u8)'0' && peek() <= (u8)'9')
            n = n * (i64)10 + (i64)(take() - (u8)'0');
        // A fraction/exponent never appears in an iface; consume defensively.
        if (peek() == (u8)'.')
            {
            take();
            while (peek() >= (u8)'0' && peek() <= (u8)'9')
                take();
            }
        v._n = neg ? (i64)0 - n : n;
        return v;
        }
    }

    // ── The interface reader ────────────────────────────────────────────────
    // Reads one `.xtc.iface`, reconstructs declaration NODES (classes, protocols,
    // free functions, globals, enums, structs, typedefs) marked NF_EXTERNAL, and
    // exposes the module's slot numbering for the Vtable to ADOPT — a client
    // re-deriving its own numbering is the classic cross-module dispatch bug.
    class IfaceImport
    {
    Array* _decls;     // of Node@ — reconstructed declarations, file order
    Map* _methodSlots; // label ("_cls_C_m") -> Number(slot)
    // The slots the library assigned to classes it does NOT export — the
    // AMBIENT ones (String, Object, …). Not declarations, so not merged with
    // methodSlots: an ABI assumption the client has to honour, nothing more.
    Map* _ambientSlots;
    Map* _protoSlots; // proto -> Map(method -> Number(slot))
    // The module's class table function (`_xtc_cnew_<hash>`), or null for an
    // interface written before class tables existed. A client's own table
    // calls it, so Object.newInstanceOfClass finds this module's classes.
    String* _classTab;
    String* _abi;      // the library's class-layout id (#1572), or null: built before 1.1
    Array* _pureSyms;  // symbols of the functions and methods it says are pure (#1589)
    // Its own-index writers (#1774): symbol -> the pairs (pointer argument,
    // index argument), flat; and a free function's name -> its pairs, or an
    // empty list for a name with none (or two functions that disagree).
    Map* _ownIdx;
    Map* _ownIdxNamed;
    Map* _summaryNamed;   // a free function's name -> "1" when one of the name is pure or such a writer, "0" when two are
    String* _source;   // the file it was read from, by name (`libUXKit-1-1.dylib`), or null (#1697)
    // The wasm package the module's symbols resolve in, or null.
    String* _pkg;
    // The names of the globals the module defines. Not declarations (a client
    // copy would be a second variable): a client's own `extern` of one of them
    // resolves in the module's package (#648).
    Set* _globals;
    Set* _declaredGlobals;   // globals declared to the unit (#1635)
    Map* _globalTypes;       // …and the type the library gives each
    Map* _classStamps;       // class name -> its layout check symbol (#1784)
    Map* _classParents;      // class name -> its parent's name, when it has one
    // The interface's text, for the tensor class names it uses (the front
    // end's tensorNamesInText).
    String* _text;
    // The block signatures its types name (#1622): one method node per
    // signature, named for the base class (`Blk$void$K$P`), its return as op
    // and its parameters as kids. The parser makes each base class from these,
    // as for a signature the unit spells itself.
    Array* _blocks;
    // The declarations of the standard-library files the library provides
    // that this unit does not see (#1674): not declared here, and their slots
    // not adopted.
    Set* _hidden;
    // The standard-library files the unit imports that a library provides
    // (Preprocessor.requestedProvided), for every interface read after.
    static Set* _requestedStd;
    // The standard-library files this unit takes from a library's copy, its
    // declarations differing from the library's (#1762): library file name ->
    // Array@ of file names. Each comes from that library's `bindableDecls`.
    static Map* _takenStd;
    static bool _pluginUnit;      // a plugin host or a plugin (#1853): adopts the slots of libRuntime's classes for them
    static Set* _providedBefore;   // the standard-library files a library imported before this one provides (#1810)
    static Map* _beforeByIface;    // …as each library first saw it, by its interface text
    // Each hidden declaration's name -> "<file>\t<library>", from every
    // interface read, for the hint an error naming it gets (#1674).
    static Map* _hiddenHints;
    static Set* _hiddenFiles;     // of String@: the standard-library files whose declarations a library hides from this pass (#1823)

    void init(void)
        {
        _pureSyms = new Array();
        _ownIdx = new Map();
        _ownIdxNamed = new Map();
        _summaryNamed = new Map();
        _text = (String*)0;
        _hidden = new Set();
        _decls = new Array();
        _methodSlots = new Map();
        _ambientSlots = new Map();
        _protoSlots = new Map();
        _classTab = (String*)0;
        _abi = (String*)0;
        _pkg = (String*)0;
        _globals = new Set();
        _declaredGlobals = new Set();
        _globalTypes = new Map();
        _classStamps = new Map();
        _classParents = new Map();
        _blocks = new Array();
        }

    String* classTab(void)
        {
        return _classTab;
        }
    // The file the interface was read from, by name: a diagnostic names it.
    String* source(void)
        {
        return _source;
        }
    String* abi(void)
        {
        return _abi;
        }
    Array* pureSyms(void)
        {
        return _pureSyms;
        }
    // An entry's effect summary (#1589): "pure" puts its symbol on the list.
    // An interface without one (an older library) says nothing, and a call
    // to it keeps a par block serial, as before.
    void notePure(JsonVal* e)
        {
        String* ef = e.memberStr((u8*)"effects");
        String* sym = e.memberStr((u8*)"symbol");
        if (ef != 0 && ef.equals(String.withCString("pure")) && sym != 0 && sym.byteLength() > (u32)0)
            _pureSyms.add((Object*)String.withString(sym));
        }
    Map* ownIdx(void)
        {
        return _ownIdx;
        }
    Map* ownIdxNamed(void)
        {
        return _ownIdxNamed;
        }
    // Whether the interface's one free function of the name is pure or an
    // own-index writer (#1774): its result is a number the parse may pass on.
    bool summarisedNamed(String* name)
        {
        String* v = (String*)_summaryNamed.get((Hashable*)name);
        return v != (String*)0 && v.equals(String.withCString("1"));
        }
    // An entry's own-index summary (#1774), `"writes": [[p, k], ...]`: the
    // pairs, flat, or 0 for none or a malformed one. A pure entry has none.
    Array* ownIdxOf(JsonVal* e)
        {
        JsonVal* w = e.member((u8*)"writes");
        if (w == (JsonVal*)0 || w.kind() != (u8)4 || w.count() == (u32)0)
            return (Array*)0;
        String* ef = e.memberStr((u8*)"effects");
        if (ef != 0 && ef.equals(String.withCString("pure")))
            return (Array*)0;
        Array* out = new Array();
        for (u32 i = (u32)0; i < w.count(); i = i + (u32)1)
            {
            JsonVal* pr = w.at(i);
            if (pr.kind() != (u8)4 || pr.count() != (u32)2)
                return (Array*)0;
            for (u32 j = (u32)0; j < (u32)2; j = j + (u32)1)
                {
                JsonVal* x = pr.at(j);
                if (x.kind() != (u8)2 || x.asNum() < (i64)0 || x.asNum() > (i64)1000)
                    return (Array*)0;
                out.add((Object*)Number.withU32((u32)x.asNum()));
                }
            }
        return out;
        }
    void noteOwnIdx(JsonVal* e)
        {
        String* sym = e.memberStr((u8*)"symbol");
        Array* pk = ownIdxOf(e);
        if (pk != (Array*)0 && sym != 0 && sym.byteLength() > (u32)0)
            _ownIdx.set((Hashable*)String.withString(sym), (Object*)pk);
        }
    // A free function's summary by its name, for the parse (#1774): an
    // overload with another summary, or none, leaves the name with none.
    void noteOwnIdxNamed(JsonVal* e)
        {
        String* name = e.memberStr((u8*)"name");
        if (name == 0 || name.byteLength() == (u32)0)
            return;
        Array* pk = ownIdxOf(e);
        String* ef = e.memberStr((u8*)"effects");
        bool sum = pk != (Array*)0 || (ef != 0 && ef.equals(String.withCString("pure")));
        bool two = _summaryNamed.get((Hashable*)name) != (Object*)0;
        _summaryNamed.set((Hashable*)String.withString(name), (Object*)String.withCString(sum && !two ? "1" : "0"));
        if (pk == (Array*)0)
            pk = new Array();
        Array* had = (Array*)_ownIdxNamed.get((Hashable*)name);
        if (had != (Array*)0 && !IfaceImport.sameNumbers(had, pk))
            pk = new Array();
        _ownIdxNamed.set((Hashable*)String.withString(name), (Object*)pk);
        }
    static bool sameNumbers(Array* a, Array* b)
        {
        if (a.count() != b.count())
            return false;
        for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
            if (((Number*)a.get(i)).asU32() != ((Number*)b.get(i)).asU32())
                return false;
        return true;
        }
    String* pkg(void)
        {
        return _pkg;
        }
    void setPkg(String* p)
        {
        _pkg = p;
        }

    Array* decls(void)
        {
        return _decls;
        }
    String* text(void)
        {
        return _text;
        }
    Set* globals(void)
        {
        return _globals;
        }
    Array* blocks(void)
        {
        return _blocks;
        }
    void readBlocks(JsonVal* bs)
        {
        if (bs == 0)
            return;
        for (u32 i = (u32)0; i < bs.count(); i = i + (u32)1)
            {
            String* nm = bs.at(i).memberStr((u8*)"name");
            if (nm == 0 || !nm.hasPrefix(String.withCString("Blk$")))
                continue;
            _blocks.add((Object*)methodNode(bs.at(i)));
            }
        }
    // The library's globals: each name (a wasm program's own `extern` of one
    // resolves in the library's package, #648) and, where the library
    // exports every one it lists (`globalsExported`, #1635), an `extern`
    // declaration of each, as a function's is, with the type the library
    // gives it.
    void readGlobals(JsonVal* gs, bool exported)
        {
        if (gs == 0)
            return;
        for (u32 i = (u32)0; i < gs.count(); i = i + (u32)1)
            {
            JsonVal* g = gs.at(i);
            String* nm = String.withString(g.memberStr((u8*)"name"));
            _globals.add((Hashable*)nm);
            if (!exported)
                continue;
            Node* vd = Node.withName((u16)nkVariableDecl, nm);
            vd.setOp(String.withString(IfaceImport.spellingOf(g)));
            vd.addFlag((u32)NF_EXTERN);
            vd.addFlag((u32)NF_EXTERNAL);
            _decls.add((Object*)vd);
            _declaredGlobals.add((Hashable*)nm);
            _globalTypes.set((Hashable*)nm, (Object*)vd.op());
            }
        }
    // The globals this library declares to the unit (#1635).
    Set* declaredGlobals(void)
        {
        return _declaredGlobals;
        }
    // The layout check symbol of each class the library exports (#1784).
    Map* classStamps(void)
        {
        return _classStamps;
        }
    // Each class's parent, by name, as the interface's records give it.
    Map* classParents(void)
        {
        return _classParents;
        }
    // The type the library gives one of them, as its interface spells it.
    String* globalType(String* name)
        {
        return (String*)_globalTypes.get((Hashable*)name);
        }

    // The load-time check of each class a library exports (#1784): name ->
    // `__xcc_class_layout_<name>_<hash>`, the hash (FNV-1a, 64 bits) of the
    // class's layout as its interface record gives it (classLayoutSig). The
    // library defines each; a client refers to the one of each class its
    // source names, so a newer build of the library that changed a class's
    // layout is refused at load. Computed from the interface on both sides,
    // so the two cannot disagree. As the reference.
    static Map* classLayoutSymbols(JsonVal* root)
        {
        Array* all = new Array();
        JsonVal* cs = root == (JsonVal*)0 ? (JsonVal*)0 : root.member((u8*)"classes");
        for (u32 i = (u32)0; cs != (JsonVal*)0 && i < cs.count(); i = i + (u32)1)
            all.add((Object*)cs.at(i));
        return IfaceImport.classLayoutSymbolsOf(all);
        }

    // The layout checks libRuntime defines (#1784, #1782): its own classes'
    // and those of the standard-library files it carries (its interface's
    // `bindable` records). It is built from the files libRuntimeSupport is
    // and serves a C or C++ object compiled for libRuntimeSupport in a
    // program that takes libRuntime, so it defines the checks such an object
    // refers to: the same names, from the same records.
    static Map* runtimeLayoutSymbols(JsonVal* root)
        {
        Array* all = new Array();
        JsonVal* cs = root == (JsonVal*)0 ? (JsonVal*)0 : root.member((u8*)"classes");
        for (u32 i = (u32)0; cs != (JsonVal*)0 && i < cs.count(); i = i + (u32)1)
            all.add((Object*)cs.at(i));
        JsonVal* bd = root == (JsonVal*)0 ? (JsonVal*)0 : root.member((u8*)"bindable");
        for (u32 f = (u32)0; bd != (JsonVal*)0 && f < bd.count(); f = f + (u32)1)
            {
            JsonVal* bc = bd.at(f).member((u8*)"classes");
            for (u32 i = (u32)0; bc != (JsonVal*)0 && i < bc.count(); i = i + (u32)1)
                all.add((Object*)bc.at(i));
            }
        return IfaceImport.classLayoutSymbolsOf(all);
        }

    // Each class's layout check, by name, for the class records `cs` (a
    // parent among them is part of its layout; of two records of one name,
    // the later counts).
    static Map* classLayoutSymbolsOf(Array* cs)
        {
        Map* out = new Map();
        Map* byName = new Map();
        for (u32 i = (u32)0; i < cs.count(); i = i + (u32)1)
            {
            String* n = ((JsonVal*)cs.get(i)).memberStr((u8*)"name");
            if (n != (String*)0 && n.byteLength() > (u32)0)
                byName.set((Hashable*)n, cs.get(i));
            }
        for (u32 i = (u32)0; i < cs.count(); i = i + (u32)1)
            {
            String* n = ((JsonVal*)cs.get(i)).memberStr((u8*)"name");
            if (n == (String*)0 || n.byteLength() == (u32)0)
                continue;
            String* sig = IfaceImport.classLayoutSig((JsonVal*)cs.get(i), byName, (JsonVal*)0, (u32)0);
            u64 h = (u64)14695981039346656037;
            for (u32 k = (u32)0; k < sig.byteLength(); k = k + (u32)1)
                h = (h ^ (u64)sig.byteAt(k)) * (u64)1099511628211;
            out.set((Hashable*)n, (Object*)String.withFormat("__xcc_class_layout_%s_%016llx", n.cString(), h));
            }
        return out;
        }

    // Each class's parent's name, for the classes of the interface `root`
    // that have one.
    static Map* classParentNames(JsonVal* root)
        {
        Map* out = new Map();
        JsonVal* cs = root == (JsonVal*)0 ? (JsonVal*)0 : root.member((u8*)"classes");
        for (u32 i = (u32)0; cs != (JsonVal*)0 && i < cs.count(); i = i + (u32)1)
            {
            String* n = cs.at(i).memberStr((u8*)"name");
            String* p = cs.at(i).memberStr((u8*)"parent");
            if (n != (String*)0 && n.byteLength() > (u32)0 && p != (String*)0 && p.byteLength() > (u32)0)
                out.set((Hashable*)n, (Object*)p);
            }
        return out;
        }

    // A class's layout, as text, from its own record alone: its name and
    // its parent's name; its fields, name and type, in order; its methods,
    // static or not, with their parameter and result types, in order, which
    // with the parent's fix its method slots. Not the parent's layout: the
    // parent's record is in some interfaces and not others, and one class
    // has one check, whichever interface or object it is read from. A client
    // refers to the check of each ancestor of a class it names too
    // (injectGlobalAbi), so a changed parent is still refused. Not the slot
    // numbers the interface lists: an interface written on its own
    // (--emit-iface) lists fewer than one an object writes, for the same
    // class. `byName`, `slots` and `depth` are unused. As the reference.
    static String* classLayoutSig(JsonVal* c, Map* byName, JsonVal* slots, u32 depth)
        {
        String* n = c.memberStr((u8*)"name");
        String* parent = c.memberStr((u8*)"parent");
        String* out = String.withFormat("%s(%s){", n.cString(), parent == (String*)0 ? "" : parent.cString());
        JsonVal* iv = c.member((u8*)"ivars");
        for (u32 i = (u32)0; iv != (JsonVal*)0 && i < iv.count(); i = i + (u32)1)
            {
            String* ivn = iv.at(i).memberStr((u8*)"name");
            String* ivt = iv.at(i).memberStr((u8*)"type");
            out.appendFormat("%s:%s;", ivn == (String*)0 ? "" : ivn.cString(), ivt == (String*)0 ? "" : ivt.cString());
            }
        out.appendCString("}[");
        JsonVal* ms = c.member((u8*)"methods");
        for (u32 i = (u32)0; ms != (JsonVal*)0 && i < ms.count(); i = i + (u32)1)
            {
            JsonVal* m = ms.at(i);
            String* mn = m.memberStr((u8*)"name");
            out.appendFormat("%s%s(", m.memberBool((u8*)"static") ? "static " : "", mn == (String*)0 ? "" : mn.cString());
            JsonVal* ps = m.member((u8*)"params");
            for (u32 j = (u32)0; ps != (JsonVal*)0 && j < ps.count(); j = j + (u32)1)
                {
                String* pt = ps.at(j).memberStr((u8*)"type");
                out.appendFormat("%s%s", j > (u32)0 ? "," : "", pt == (String*)0 ? "" : pt.cString());
                }
            out.appendCString(")");
            JsonVal* rs = m.member((u8*)"returns");
            for (u32 j = (u32)0; rs != (JsonVal*)0 && j < rs.count(); j = j + (u32)1)
                if (rs.at(j).kind() == (u8)3)
                    out.appendFormat("%s%s", j > (u32)0 ? "," : "", rs.at(j).asStr().cString());
            out.appendCString(";");
            }
        out.appendCString("]");
        return out;
        }

    // The load-time check of a public global (#1635): the symbol a library
    // defines for it, named with a hash of its type as the interface spells
    // it (FNV-1a, 32 bits). A client refers to the one of each global it
    // names, so a library whose global changed type is refused at load.
    static String* globalAbiSymbol(String* name, String* type)
        {
        u32 h = (u32)2166136261;
        for (u32 i = (u32)0; type != (String*)0 && i < type.byteLength(); i = i + (u32)1)
            h = (h ^ (u32)type.byteAt(i)) * (u32)16777619;
        return String.withFormat("__xcc_global_abi_%s_%08x", name.cString(), h);
        }
    Map* methodSlots(void)
        {
        return _methodSlots;
        }
    Map* ambientSlots(void)
        {
        return _ambientSlots;
        }
    Map* protoSlots(void)
        {
        return _protoSlots;
        }

    // The `xtc.iface` CUSTOM SECTION of a wasm module, as text — the wasm
    // analogue of the ELF section, written by `--emit-lib`. Returns null when
    // the file is not a wasm module or carries no such section, so the caller
    // can say which of the two it was.
    //
    // Only the section HEADERS are walked: id, then a LEB128 length, then the
    // body. A custom section (id 0) starts with its own LEB128-prefixed name.
    // Nothing else in the module is decoded — a reader that understood the
    // whole format would be a second wasm parser to keep in step with the
    // writer, and this needs to know one thing.
    static String* wasmIfaceSection(String* path)
        {
        Data* d = Files.readData(path);
        if (d == (Data*)0 || d.length() < (u32)8)
            return (String*)0;
        if (d.byteAt((u32)0) != (u8)0 || d.byteAt((u32)1) != (u8)$61 || d.byteAt((u32)2) != (u8)$73 || d.byteAt((u32)3) != (u8)$6D)
            return (String*)0; // not "\0asm"
        u32 i = (u32)8;
        while (i < d.length())
            {
            u8 id = d.byteAt(i);
            i = i + (u32)1;
            u32 len = (u32)0;
            u32 shift = (u32)0;
            while (i < d.length())
                {
                u8 b = d.byteAt(i);
                i = i + (u32)1;
                len = len | (((u32)(b & (u8)$7F)) << shift);
                shift = shift + (u32)7;
                if ((b & (u8)$80) == (u8)0)
                    break;
                }
            if (i + len > d.length())
                return (String*)0; // truncated
            u32 end = i + len;
            if (id == (u8)0)
                {
                u32 j = i;
                u32 nlen = (u32)0;
                u32 nsh = (u32)0;
                while (j < end)
                    {
                    u8 b = d.byteAt(j);
                    j = j + (u32)1;
                    nlen = nlen | (((u32)(b & (u8)$7F)) << nsh);
                    nsh = nsh + (u32)7;
                    if ((b & (u8)$80) == (u8)0)
                        break;
                    }
                String* nm = new String();
                for (u32 k = (u32)0; k < nlen && j + k < end; k = k + (u32)1)
                    nm.appendByte(d.byteAt(j + k));
                if (nm.equals(String.withCString("xtc.iface")))
                    {
                    String* out = new String();
                    for (u32 k = j + nlen; k < end; k = k + (u32)1)
                        out.appendByte(d.byteAt(k));
                    return out;
                    }
                }
            i = end;
            }
        return (String*)0;
        }

    // The `__XTC,__iface` SECTION of a Mach-O dylib, as text — the Mach-O
    // analogue of the wasm custom section. Only the load commands are walked:
    // header (32 bytes), then ncmds commands, each `cmd, cmdsize, …`. A
    // segment_command_64 is followed by its section_64 headers, and a
    // section_64 is sectname[16], segname[16], addr(8), size(8), offset(4)…
    // Nothing else in the file is decoded — a reader that understood the whole
    // format would be a second Mach-O parser to keep in step with the writer.
    static String* machoIfaceSection(String* path)
        {
        Data* d = Files.readData(path);
        if (d == (Data*)0 || d.length() < (u32)32)
            return (String*)0;
        // MH_MAGIC_64, little-endian: CF FA ED FE
        if (d.byteAt((u32)0) != (u8)$CF || d.byteAt((u32)1) != (u8)$FA || d.byteAt((u32)2) != (u8)$ED || d.byteAt((u32)3) != (u8)$FE)
            return (String*)0;
        u32 ncmds = IfaceImport.le32(d, (u32)16);
        u32 at = (u32)32;
        for (u32 c = (u32)0; c < ncmds && at + (u32)8 <= d.length(); c = c + (u32)1)
            {
            u32 cmd = IfaceImport.le32(d, at);
            u32 size = IfaceImport.le32(d, at + (u32)4);
            if (size == (u32)0)
                return (String*)0; // malformed
            // LC_SEGMENT_64
            if (cmd == (u32)$19)
                {
                u32 nsects = IfaceImport.le32(d, at + (u32)64);
                u32 sec = at + (u32)72;
                for (u32 k = (u32)0; k < nsects && sec + (u32)80 <= d.length();
                     k = k + (u32)1)
                    {
                    if (IfaceImport.nameIs(d, sec, "__iface"))
                        {
                        u32 off = IfaceImport.le32(d, sec + (u32)48);
                        u32 len = IfaceImport.le32(d, sec + (u32)40); // size low half
                        if (off + len > d.length())
                            return (String*)0;
                        String* out = new String();
                        for (u32 i = (u32)0; i < len; i = i + (u32)1)
                            out.appendByte(d.byteAt(off + i));
                        return out;
                        }
                    sec = sec + (u32)80;
                    }
                }
            at = at + size;
            }
        return (String*)0;
        }

    // Every name a Mach-O dylib EXPORTS, read out of its dyld export trie.
    // The trie is what dyld itself consults, so it is the honest answer to
    // "does this library provide X" — the symbol table also lists private
    // definitions, and binding against one of those produces a library that
    // links and then cannot be loaded.
    //
    // A node is: terminalSize (ULEB); if non-zero, flags (ULEB) and address
    // (ULEB); then childCount (1 byte); then that many (NUL-terminated edge
    // string, child-offset ULEB) pairs. Names accumulate down the edges.
    // A Mach-O dylib's install name (LC_ID_DYLIB), or null when it has none:
    // what a program that links it records as its load path, as Apple's
    // linker does. Not the name the file was found under: a library reached
    // through `libUXKit.dylib -> libUXKit-1-1.dylib` is asked for by its
    // versioned name, or the program stops loading where only that is
    // installed (#1699).
    static String* machoInstallName(String* path)
        {
        Data* d = Files.readData(path);
        if (d == (Data*)0 || d.length() < (u32)32)
            return (String*)0;
        if (d.byteAt((u32)0) != (u8)$CF || d.byteAt((u32)1) != (u8)$FA || d.byteAt((u32)2) != (u8)$ED || d.byteAt((u32)3) != (u8)$FE)
            return (String*)0;
        u32 ncmds = IfaceImport.le32(d, (u32)16);
        u32 at = (u32)32;
        for (u32 c = (u32)0; c < ncmds && at + (u32)8 <= d.length(); c = c + (u32)1)
            {
            u32 cmd = IfaceImport.le32(d, at);
            u32 size = IfaceImport.le32(d, at + (u32)4);
            if (size == (u32)0)
                return (String*)0;
            if (cmd == (u32)$D && at + (u32)12 <= d.length())
                {
                u32 k = at + IfaceImport.le32(d, at + (u32)8);
                String* nm = new String();
                while (k < at + size && k < d.length() && d.byteAt(k) != (u8)0)
                    {
                    nm.appendByte(d.byteAt(k));
                    k = k + (u32)1;
                    }
                return nm.byteLength() > (u32)0 ? nm : (String*)0;
                }
            at = at + size;
            }
        return (String*)0;
        }

    static Array* machoExports(String* path)
        {
        Array* out = new Array();
        Data* d = Files.readData(path);
        if (d == (Data*)0 || d.length() < (u32)32)
            return out;
        if (d.byteAt((u32)0) != (u8)$CF || d.byteAt((u32)1) != (u8)$FA || d.byteAt((u32)2) != (u8)$ED || d.byteAt((u32)3) != (u8)$FE)
            return out;
        u32 ncmds = IfaceImport.le32(d, (u32)16);
        u32 at = (u32)32;
        u32 expOff = (u32)0;
        u32 expLen = (u32)0;
        for (u32 c = (u32)0; c < ncmds && at + (u32)8 <= d.length(); c = c + (u32)1)
            {
            u32 cmd = IfaceImport.le32(d, at);
            u32 size = IfaceImport.le32(d, at + (u32)4);
            if (size == (u32)0)
                return out;
            // LC_DYLD_INFO / LC_DYLD_INFO_ONLY carry the trie's extent at the
            // end of their fixed layout.
            if (cmd == (u32)$22 || cmd == (u32)$80000022)
                {
                expOff = IfaceImport.le32(d, at + (u32)40);
                expLen = IfaceImport.le32(d, at + (u32)44);
                }
            // LC_DYLD_EXPORTS_TRIE is what a CURRENT linker emits instead — a
            // linkedit_data_command, so the extent is at +8/+12. Reading only
            // the legacy command meant a clang-built dylib reported NO exports:
            // the import went unclaimed, dyld looked for it in libSystem, and
            // the program died at launch naming a symbol the dylib plainly has.
            // Our own writer emits LC_DYLD_INFO, which is why every test of
            // this path passed while nothing built by clang worked.
            if (cmd == (u32)$80000033)
                {
                expOff = IfaceImport.le32(d, at + (u32)8);
                expLen = IfaceImport.le32(d, at + (u32)12);
                }
            at = at + size;
            }
        if (expLen == (u32)0 || expOff + expLen > d.length())
            return out;
        IfaceImport.walkTrie(d, expOff, expOff, expOff + expLen,
                             String.withCString(""), out, Data.withLength(expLen));
        return out;
        }

    // `seen` marks each node offset once visited (#334): a malformed trie can
    // point a child back at an ancestor, and a reader that loops forever on a
    // bad input is worse than one that gives up on it. It was a depth cap of
    // 64, which also cut off a well-formed trie deeper than that: exports
    // that share prefixes branch once per shared run, so a library of long,
    // similar names went past it and lost the names below.
    static void walkTrie(Data* d, u32 base, u32 at, u32 end,
                         String* prefix, Array* out, Data* seen)
        {
        if (at >= end || seen.byteAt(at - base) != (u8)0)
            return;
        seen.setByteAt(at - base, (u8)1);
        u32 p = at;
        u32 termSize = (u32)0;
        u32 shift = (u32)0;
        while (p < end)
            {
            u8 b = d.byteAt(p);
            p = p + (u32)1;
            termSize = termSize | (((u32)(b & (u8)$7F)) << shift);
            shift = shift + (u32)7;
            if ((b & (u8)$80) == (u8)0)
                break;
            }
        if (termSize > (u32)0)
            {
            out.add((Object*)String.withString(prefix));
            p = p + termSize;
            }
        if (p >= end)
            return;
        u32 kids = (u32)d.byteAt(p);
        p = p + (u32)1;
        for (u32 k = (u32)0; k < kids && p < end; k = k + (u32)1)
            {
            String* edge = String.withString(prefix);
            while (p < end && d.byteAt(p) != (u8)0)
                {
                edge.appendByte(d.byteAt(p));
                p = p + (u32)1;
                }
            p = p + (u32)1; // the NUL
            u32 kidOff = (u32)0;
            u32 ksh = (u32)0;
            while (p < end)
                {
                u8 b = d.byteAt(p);
                p = p + (u32)1;
                kidOff = kidOff | (((u32)(b & (u8)$7F)) << ksh);
                ksh = ksh + (u32)7;
                if ((b & (u8)$80) == (u8)0)
                    break;
                }
            IfaceImport.walkTrie(d, base, base + kidOff, end, edge, out, seen);
            }
        }

    static u32 le32(Data* d, u32 at)
        {
        return (u32)d.byteAt(at) | ((u32)d.byteAt(at + (u32)1) << (u32)8) | ((u32)d.byteAt(at + (u32)2) << (u32)16) | ((u32)d.byteAt(at + (u32)3) << (u32)24);
        }

    // A fixed-width, NUL-padded 16-byte name field equals `want`.
    static bool nameIs(Data* d, u32 at, string want)
        {
        String* w = String.withCString(want);
        if (w.byteLength() > (u32)16)
            return false;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            {
            u8 have = d.byteAt(at + i);
            u8 expect = i < w.byteLength() ? w.byteAt(i) : (u8)0;
            if (have != expect)
                return false;
            }
        return true;
        }

    // The `xtciface` SECTION of a win64 DLL (bug 255). COFF caps a section
    // name at eight bytes, hence the spelling. Walked through the PE section
    // table; the section's virtual size is the interface's length, and any
    // NUL padding after it is dropped.
    static String* peIfaceSection(String* path)
        {
        Data* d = Files.readData(path);
        if (d == (Data*)0 || d.length() < (u32)$40)
            return (String*)0;
        if (d.byteAt((u32)0) != (u8)'M' || d.byteAt((u32)1) != (u8)'Z')
            return (String*)0;
        u32 pe = IfaceImport.le32(d, (u32)$3C);
        if (pe + (u32)24 > d.length() || IfaceImport.le32(d, pe) != (u32)$00004550)
            return (String*)0;
        u32 nsect = IfaceImport.le16(d, pe + (u32)6);
        u32 secTab = pe + (u32)24 + IfaceImport.le16(d, pe + (u32)20);
        for (u32 i = (u32)0; i < nsect; i = i + (u32)1)
            {
            u32 rec = secTab + i * (u32)40;
            if (rec + (u32)40 > d.length())
                return (String*)0;
            bool hit = true;
            string want = "xtciface";
            String* w = String.withCString(want);
            for (u32 k = (u32)0; k < (u32)8; k = k + (u32)1)
                if (d.byteAt(rec + k) != w.byteAt(k))
                    hit = false;
            if (!hit)
                continue;
            u32 vsz = IfaceImport.le32(d, rec + (u32)8);
            u32 rawSz = IfaceImport.le32(d, rec + (u32)16);
            u32 rawPtr = IfaceImport.le32(d, rec + (u32)20);
            u32 len = vsz < rawSz ? vsz : rawSz;
            if (rawPtr + len > d.length())
                return (String*)0;
            while (len > (u32)0 && d.byteAt(rawPtr + len - (u32)1) == (u8)0)
                len = len - (u32)1;
            String* out = new String();
            for (u32 b = (u32)0; b < len; b = b + (u32)1)
                out.appendByte(d.byteAt(rawPtr + b));
            return out;
            }
        return (String*)0;
        }

    // The `.xtc.iface` SECTION of an ELF shared object — the ELF analogue of
    // the wasm custom section and the Mach-O `__XTC,__iface`. Section headers
    // only: our own writer emits them for readers like this one.
    static String* elfIfaceSection(String* path)
        {
        Data* d = Files.readData(path);
        // ELF32 or ELF64, through the one section-table reader: an arm9 `.so`
        // is ELF32, and every offset moves with the class.
        Array* secs = ElfRead.sections(d);
        if (secs == (Array*)0)
            return (String*)0;
        for (u32 i = (u32)0; i < secs.count(); i = i + (u32)1)
            {
            ElfSec* s = (ElfSec*)secs.get(i);
            if (!s.name().equals(String.withCString(".xtc.iface")))
                continue;
            u32 off = (u32)s.off();
            u32 len = (u32)s.size();
            String* out = new String();
            for (u32 b = (u32)0; b < len; b = b + (u32)1)
                out.appendByte(d.byteAt(off + b));
            return out;
            }
        return (String*)0;
        }

    static u32 le16(Data* d, u32 at)
        {
        return (u32)d.byteAt(at) | ((u32)d.byteAt(at + (u32)1) << (u32)8);
        }

    // The interface JSON of a library file or a bare `.xtc.iface`, or null.
    // Each library's interface text and parsed root, by path: a unit reads a
    // library's interface a dozen times (its state, hashes, defines,
    // declarations…). Kept for one pass over a unit (setRequestedStd clears
    // them), since one xcc run may build a library and then import it.
    static Map* _ifaceTexts;
    static Map* _ifaceRoots;
    static String* ifaceText(String* path)
        {
        if (_ifaceTexts == (Map*)0)
            _ifaceTexts = new Map();
        String* had = (String*)_ifaceTexts.get((Hashable*)path);
        if (had != (String*)0)
            return had;
        String* text = IfaceImport.ifaceTextRead(path);
        if (text != (String*)0)
            _ifaceTexts.set((Hashable*)path, (Object*)text);
        return text;
        }
    // …parsed once: no reader changes it (stdRecordAbi edits a copy).
    static JsonVal* ifaceRoot(String* path)
        {
        if (_ifaceRoots == (Map*)0)
            _ifaceRoots = new Map();
        JsonVal* had = (JsonVal*)_ifaceRoots.get((Hashable*)path);
        if (had != (JsonVal*)0)
            return had;
        String* text = IfaceImport.ifaceText(path);
        JsonVal* root = text == (String*)0 ? (JsonVal*)0 : JsonParser.parse(text);
        if (root != (JsonVal*)0)
            _ifaceRoots.set((Hashable*)path, (Object*)root);
        return root;
        }
    static String* ifaceTextRead(String* path)
        {
        String* text = (String*)0;
        String* lower = path.lowercased();
        if (path.hasSuffix(String.withCString(".xtc.iface")))
            return Files.readText(path);
        text = IfaceImport.elfIfaceSection(path);
        if (text == 0)
            text = IfaceImport.machoIfaceSection(path);
        if (text == 0)
            text = IfaceImport.peIfaceSection(path);
        if (text == 0)
            text = IfaceImport.wasmIfaceSection(path);
        bool container = lower.hasSuffix(String.withCString(".so")) || lower.hasSuffix(String.withCString(".dylib"))
            || lower.hasSuffix(String.withCString(".dll")) || lower.hasSuffix(String.withCString(".wasm"));
        if (text == 0 && !container)
            text = Files.readText(path);
        return text;
        }

    // The interface format a library carries when this compiler cannot read
    // it, else -1 (readable, or no xc interface: a C library). As the import
    // gate below; the preprocessor skips such a library and keeps looking
    // (owner, 2026-11-02). As the reference's unreadableIfaceVersionOf.
    static i64 unreadableVersion(String* path)
        {
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return (i64)-1;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        if (root == 0 || root.kind() != (u8)5)
            return (i64)-1;
        JsonVal* ver = root.member((u8*)"ifaceVersion");
        i64 v = ver == 0 ? (i64)0 : ver.asNum();
        if (v != (i64)3)
            return v < (i64)1 ? (i64)1 : v;
        // a v3 from before `throws` was recorded (#1438)
        if (!root.memberBool((u8*)"throwsKnown"))
            return (i64)3;
        return (i64)-1;
        }

    // The standard-library files a library's interface names (`stdImports`,
    // bug 637), which a client imports as source. Empty when there are none.
    static Array* stdImportsOf(String* path)
        {
        Array* out = new Array();
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return out;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        JsonVal* a = root == (JsonVal*)0 ? (JsonVal*)0 : root.member("stdImports");
        for (u32 i = (u32)0; a != (JsonVal*)0 && i < a.count(); i = i + (u32)1)
            {
            String* nm = a.at(i).asStr();
            if (nm != (String*)0)
                out.add((Object*)nm);
            }
        return out;
        }

    // The class-layout id a library's interface records (#1572), or null for
    // none: a wasm32 client writes it into its loader, which checks the
    // library exports `__xcc_class_abi_<generation>_<id>` (a library loaded
    // through another name, libUXKit.wasm for libUXKit-1-1.wasm, keeps its id).
    static String* abiOf(String* path)
        {
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return (String*)0;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        String* ab = root == (JsonVal*)0 ? (String*)0 : root.memberStr((u8*)"abi");
        return ab != (String*)0 && ab.byteLength() > (u32)0 ? String.withString(ab) : (String*)0;
        }

    // The standard-library files a library provides (libRuntime's
    // `provides`): a client skips their source. Empty for any other library.
    static Array* providesOf(String* path)
        {
        Array* out = new Array();
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return out;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        JsonVal* a = root == (JsonVal*)0 ? (JsonVal*)0 : root.member("provides");
        for (u32 i = (u32)0; a != (JsonVal*)0 && i < a.count(); i = i + (u32)1)
            {
            String* nm = a.at(i).asStr();
            if (nm != (String*)0)
                out.add((Object*)nm);
            }
        return out;
        }

    // A library's own #defines (`defines`), which a client defines on
    // importing it. Empty when there are none.
    static Array* definesOf(String* path)
        {
        Array* out = new Array();
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return out;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        JsonVal* a = root == (JsonVal*)0 ? (JsonVal*)0 : root.member("defines");
        for (u32 i = (u32)0; a != (JsonVal*)0 && i < a.count(); i = i + (u32)1)
            {
            String* d = a.at(i).asStr();
            if (d != (String*)0)
                out.add((Object*)d);
            }
        // …and those of the files the unit takes from it (#1762).
        Array* tk = IfaceImport.takenFrom(path);
        JsonVal* bd = tk.count() > (u32)0 && root != (JsonVal*)0 ? root.member("bindableDecls") : (JsonVal*)0;
        for (u32 f = (u32)0; bd != (JsonVal*)0 && f < tk.count(); f = f + (u32)1)
            {
            JsonVal* one = bd.member(((String*)tk.get(f)).cString());
            JsonVal* da = one == (JsonVal*)0 ? (JsonVal*)0 : one.member("defines");
            for (u32 i = (u32)0; da != (JsonVal*)0 && i < da.count(); i = i + (u32)1)
                if (da.at(i).asStr() != (String*)0)
                    out.add((Object*)da.at(i).asStr());
            }
        return out;
        }

    static void setTakenStd(Map* m)
        {
        _takenStd = m;
        }
    // The files the unit takes from the library at `path` (#1762), or none.
    static Array* takenFrom(String* path)
        {
        Array* a = _takenStd == (Map*)0 ? (Array*)0 : (Array*)_takenStd.get((Hashable*)path.lastPathComponent());
        return a == (Array*)0 ? new Array() : a;
        }

    // Whether a library says it was built of xc alone (`pure`, #15).
    // A library's `"parDevices": "cpu"` (#1995).
    static bool parCpuOf(String* path)
        {
        if (path.hasPrefix(String.withCString("framework:")) || IfaceImport.ifaceText(path) == 0)
            return false;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        String* v = root == (JsonVal*)0 ? (String*)0 : root.memberStr((u8*)"parDevices");
        return v != (String*)0 && v.equals(String.withCString("cpu"));
        }

    static bool pureOf(String* path)
        {
        if (path.hasPrefix(String.withCString("framework:")))
            return false;
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return false;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        JsonVal* v = root == (JsonVal*)0 ? (JsonVal*)0 : root.member("pure");
        return v != (JsonVal*)0 && v.asBool();
        }

    // A library's `stdState`: the hash of the standard-library sources it was
    // built with (Frontend.xc's stdStateHashOf). Null when it has none.
    static String* stdStateOf(String* path)
        {
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return (String*)0;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        JsonVal* v = root == (JsonVal*)0 ? (JsonVal*)0 : root.member("stdState");
        return v == (JsonVal*)0 ? (String*)0 : v.asStr();
        }

    // A library's `stdHashes`: each standard-library file's own hash, by
    // name (Frontend.xc's stdFileHashes). Null when it records none.
    // A library's `bindable` (#1762): the standard-library files it compiles
    // as its own copies, file name -> their classes; 0 when it records none.
    static JsonVal* bindableOf(String* path)
        {
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return (JsonVal*)0;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        return root == (JsonVal*)0 ? (JsonVal*)0 : root.member("bindable");
        }

    // …and its `bindableDecls` (#1762): all each of those files declares; 0
    // when it records none.
    static JsonVal* bindableDeclsOf(String* path)
        {
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return (JsonVal*)0;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        return root == (JsonVal*)0 ? (JsonVal*)0 : root.member("bindableDecls");
        }

    // libRuntime's files for plugin hosts and their plugins (#1853), or empty.
    static Array* pluginSharedOf(String* path)
        {
        Array* out = new Array();
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return out;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        JsonVal* a = root == (JsonVal*)0 ? (JsonVal*)0 : root.member("pluginShared");
        for (u32 i = (u32)0; a != (JsonVal*)0 && i < a.count(); i = i + (u32)1)
            if (a.at(i).asStr() != (String*)0)
                out.add((Object*)a.at(i).asStr());
        return out;
        }
    // The state a library carries, as a plugin records it to be matched (#1870):
    // its `stdState`, and the hash of its files for plugin hosts and their
    // plugins after a `+` (#1853), so a libRuntime whose shared files differ is
    // another one.
    static String* runtimeStateOf(String* path)
        {
        String* st = IfaceImport.stdStateOf(path);
        String* text = IfaceImport.ifaceText(path);
        if (st == (String*)0 || text == 0)
            return st;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        JsonVal* v = root == (JsonVal*)0 ? (JsonVal*)0 : root.member("pluginSharedState");
        if (v == (JsonVal*)0 || v.asStr() == (String*)0)
            return st;
        return String.withFormat("%s+%s", st.cString(), v.asStr().cString());
        }

    static JsonVal* stdHashesOf(String* path)
        {
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return (JsonVal*)0;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        return root == (JsonVal*)0 ? (JsonVal*)0 : root.member("stdHashes");
        }

    // On a compact-objects target an interface must be v2 (the front end sets
    // this from the target row); elsewhere v1 is still the layout.
    static void setPluginUnit(bool b)
        {
        _pluginUnit = b;
        }
    static void setRequestedStd(Set* s)
        {
        _requestedStd = s;
        _ifaceTexts = new Map();
        _ifaceRoots = new Map();
        _hiddenFiles = new Set();
        // A new unit: no library imported yet (#1810).
        _providedBefore = new Set();
        _beforeByIface = new Map();
        }

    // What a library's interface keeps from this unit (#1674): each
    // declaration of a standard-library file it provides (`stdDecls`), unless
    // the unit imports that file, or a declaration it sees names it, as a
    // superclass, protocol, field, parameter, result or typedef target,
    // followed to a fixpoint. The same rule as the reference.
    static Set* hiddenStd(JsonVal* root, String* key)
        {
        Set* hidden = new Set();
        JsonVal* sd = root.member((u8*)"stdDecls");
        if (sd == (JsonVal*)0 || sd.kind() != (u8)5)
            return hidden;
        for (u32 i = (u32)0; i < sd._keys.count(); i = i + (u32)1)
            {
            JsonVal* f = (JsonVal*)sd._items.get(i);
            if (f.kind() == (u8)3 && (_requestedStd == (Set*)0 || !_requestedStd.contains((Hashable*)f.asStr())))
                hidden.add((Hashable*)(String*)sd._keys.get(i));
            }
        if (hidden.count() == (u32)0)
            {
            IfaceImport.hideProvidedBefore(root, key, hidden);
            return hidden;
            }
        Set* shown = new Set();
        Map* byName = new Map();   // hidden name -> Array@ of its records (and categories on it)
        Array* work = new Array();
        u8* lists[6];
        lists[0] = (u8*)"classes"; lists[1] = (u8*)"protocols"; lists[2] = (u8*)"functions";
        lists[3] = (u8*)"structs"; lists[4] = (u8*)"typedefs"; lists[5] = (u8*)"enums";
        for (u32 l = (u32)0; l < (u32)7; l = l + (u32)1)
            {
            JsonVal* a = root.member(l == (u32)6 ? (u8*)"categories" : lists[l]);
            for (u32 i = (u32)0; a != (JsonVal*)0 && i < a.count(); i = i + (u32)1)
                {
                JsonVal* r = a.at(i);
                String* n = r.memberStr(l == (u32)6 ? (u8*)"host" : (u8*)"name");
                if (n == (String*)0 || !hidden.contains((Hashable*)n))
                    {
                    work.add((Object*)r);
                    continue;
                    }
                Array* rs = (Array*)byName.get((Hashable*)n);
                if (rs == (Array*)0)
                    {
                    rs = new Array();
                    byName.set((Hashable*)n, (Object*)rs);
                    }
                rs.add((Object*)r);
                }
            }
        // A library's public globals are API too (#1635): a class one names
        // is shown.
        JsonVal* ga = root.memberBool((u8*)"globalsExported") ? root.member((u8*)"globals") : (JsonVal*)0;
        for (u32 i = (u32)0; ga != (JsonVal*)0 && i < ga.count(); i = i + (u32)1)
            work.add((Object*)ga.at(i));
        while (work.count() > (u32)0)
            {
            JsonVal* r = (JsonVal*)work.get(work.count() - (u32)1);
            work.removeLast();
            Array* names = new Array();
            IfaceImport.typeNames(r, names);
            for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
                {
                String* t = (String*)names.get(i);
                if (!hidden.contains((Hashable*)t) || shown.contains((Hashable*)t))
                    continue;
                shown.add((Hashable*)t);
                Array* rs = (Array*)byName.get((Hashable*)t);
                for (u32 j = (u32)0; rs != (Array*)0 && j < rs.count(); j = j + (u32)1)
                    work.add(rs.get(j));
                }
            }
        Set* out = new Set();
        Array* all = hidden.allObjects();
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            if (!shown.contains((Hashable*)all.get(i)))
                out.add((Hashable*)all.get(i));
        IfaceImport.hideProvidedBefore(root, key, out);
        return out;
        }

    // A declaration of a standard-library file a library imported EARLIER
    // provides too stays hidden, whatever names it: that library's is the
    // one the unit sees, as its copy is the one the process uses (#1696). Two
    // libraries both declaring it were two definitions of one class (#1810).
    // Then this library's provided files join the set.
    // A library is asked by each pass that reads it; the set it is compared
    // with is the one it first saw, kept by its interface text.
    static void hideProvidedBefore(JsonVal* root, String* key, Set* out)
        {
        JsonVal* sd = root.member((u8*)"stdDecls");
        if (sd == (JsonVal*)0 || sd.kind() != (u8)5)
            return;
        if (_providedBefore == (Set*)0)
            _providedBefore = new Set();
        if (_beforeByIface == (Map*)0)
            _beforeByIface = new Map();
        Set* before = (Set*)_beforeByIface.get((Hashable*)key);
        if (before == (Set*)0)
            {
            before = new Set();
            Array* pb = _providedBefore.allObjects();
            for (u32 i = (u32)0; i < pb.count(); i = i + (u32)1)
                before.add((Hashable*)pb.get(i));
            _beforeByIface.set((Hashable*)key, (Object*)before);
            for (u32 i = (u32)0; i < sd._keys.count(); i = i + (u32)1)
                {
                JsonVal* f = (JsonVal*)sd._items.get(i);
                if (f.kind() == (u8)3)
                    _providedBefore.add((Hashable*)f.asStr());
                }
            }
        for (u32 i = (u32)0; i < sd._keys.count(); i = i + (u32)1)
            {
            JsonVal* f = (JsonVal*)sd._items.get(i);
            if (f.kind() == (u8)3 && before.contains((Hashable*)f.asStr()))
                out.add((Hashable*)(String*)sd._keys.get(i));
            }
        }

    // The identifiers in the types a record names: its `parent`, `type` and
    // `target`, its `protocols` and `returns`, and those of its `ivars`,
    // `methods`, `params` and `fields`.
    static void typeNames(JsonVal* r, Array* out)
        {
        if (r == (JsonVal*)0 || r.kind() != (u8)5)
            return;
        for (u32 i = (u32)0; i < r._keys.count(); i = i + (u32)1)
            {
            String* k = (String*)r._keys.get(i);
            JsonVal* v = (JsonVal*)r._items.get(i);
            if (k.equals(String.withCString("parent")) || k.equals(String.withCString("type"))
                || k.equals(String.withCString("target")))
                {
                if (v.kind() == (u8)3)
                    IfaceImport.identifiers(v.asStr(), out);
                }
            else if (k.equals(String.withCString("protocols")) || k.equals(String.withCString("returns")))
                {
                for (u32 j = (u32)0; j < v.count(); j = j + (u32)1)
                    if (v.at(j).kind() == (u8)3)
                        IfaceImport.identifiers(v.at(j).asStr(), out);
                }
            else if (k.equals(String.withCString("ivars")) || k.equals(String.withCString("methods"))
                     || k.equals(String.withCString("params")) || k.equals(String.withCString("fields"))
                     || k.equals(String.withCString("statics")))
                {
                for (u32 j = (u32)0; j < v.count(); j = j + (u32)1)
                    IfaceImport.typeNames(v.at(j), out);
                }
            }
        }

    // Each run of letters, digits and `_` in a type's spelling that does not
    // start with a digit.
    // A record's type: its full spelling where the interface gives one
    // (#1668), else the erased `type`. As the reference.
    static String* spellingOf(JsonVal* r)
        {
        String* g = r.memberStr((u8*)"generic");
        return g != (String*)0 ? g : r.memberStr((u8*)"type");
        }

    // A record's returns: `genericReturns` where given, one per return.
    static JsonVal* returnsOf(JsonVal* r)
        {
        JsonVal* rets = r.member((u8*)"returns");
        JsonVal* g = r.member((u8*)"genericReturns");
        if (g != (JsonVal*)0 && rets != (JsonVal*)0 && g.kind() == (u8)4 && g.count() == rets.count())
            return g;
        return rets;
        }

    static void identifiers(String* s, Array* out)
        {
        u32 n = s.byteLength();
        u32 i = (u32)0;
        while (i < n)
            {
            u8 c = s.byteAt(i);
            bool word = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || c == (u8)'_';
            if (!word)
                {
                i = i + (u32)1;
                continue;
                }
            u32 j = i;
            while (j < n)
                {
                u8 d = s.byteAt(j);
                if (!((d >= (u8)'a' && d <= (u8)'z') || (d >= (u8)'A' && d <= (u8)'Z') || (d >= (u8)'0' && d <= (u8)'9')
                      || d == (u8)'_'))
                    break;
                j = j + (u32)1;
                }
            out.add((Object*)s.substringBytes(i, j - i));
            i = j;
            }
        }

    // The class a slot label (`_cls_<C>_<m>`) belongs to: the longest of the
    // interface's class names that fits, since a name may hold `_`.
    static String* slotOwner(String* key, Array* classNames)
        {
        String* best = (String*)0;
        for (u32 i = (u32)0; i < classNames.count(); i = i + (u32)1)
            {
            String* c = (String*)classNames.get(i);
            String* pre = String.withCString("_cls_");
            pre.append(c);
            pre.appendCString("_");
            if (key.hasPrefix(pre) && (best == (String*)0 || c.byteLength() > best.byteLength()))
                best = c;
            }
        return best;
        }

    // Records where each of an interface's hidden declarations lives, for
    // hintFor: the file, by `stdDecls`, and the library, by its file's name
    // without the extension. The first library read keeps a name.
    // A library this pass imports keeps declarations of standard-library
    // file `file` to itself (#1823).
    static bool hidesFile(String* file)
        {
        return _hiddenFiles != (Set*)0 && _hiddenFiles.contains((Hashable*)file);
        }

    static void noteHidden(JsonVal* root, Set* hidden, String* source)
        {
        if (hidden.count() == (u32)0)
            return;
        if (_hiddenHints == (Map*)0)
            _hiddenHints = new Map();
        JsonVal* sd = root.member((u8*)"stdDecls");
        String* lib = source == (String*)0 ? String.withCString("a library") : source.deletingPathExtension();
        for (u32 i = (u32)0; sd != (JsonVal*)0 && i < sd._keys.count(); i = i + (u32)1)
            {
            String* n = (String*)sd._keys.get(i);
            JsonVal* f = (JsonVal*)sd._items.get(i);
            if (f.kind() == (u8)3 && hidden.contains((Hashable*)n) && _hiddenFiles != (Set*)0)
                _hiddenFiles.add((Hashable*)String.withString(f.asStr()));
            if (f.kind() != (u8)3 || !hidden.contains((Hashable*)n) || _hiddenHints.get((Hashable*)n) != (Object*)0)
                continue;
            String* v = String.withString(f.asStr());
            v.appendCString("\t");
            v.append(lib);
            _hiddenHints.set((Hashable*)n, (Object*)v);
            }
        }

    // An error that names a declaration a library keeps to itself, with how
    // to see it (#1674): "Undefined identifier 'Number'" (or "Unknown type
    // 'Number'", "`new` on unknown type 'Number'", "Unknown parent class
    // 'Number'") ends with ": Number is in Number.xc, which libSCLib uses
    // privately; #import "Number.xc" to use it here". Any other message is
    // returned as it is.
    static String* withHint(String* msg)
        {
        if (_hiddenHints == (Map*)0 || msg == (String*)0)
            return msg;
        u8* heads[4];
        heads[0] = (u8*)"Undefined identifier '"; heads[1] = (u8*)"Unknown type '"; heads[2] = (u8*)"`new` on unknown type '";
        heads[3] = (u8*)"Unknown parent class '";
        for (u32 h = (u32)0; h < (u32)4; h = h + (u32)1)
            {
            String* head = String.withCString(heads[h]);
            u32 at = msg.byteIndexOf(head);
            if (at == String.notFound())
                continue;
            u32 b = at + head.byteLength();
            u32 e = b;
            while (e < msg.byteLength() && msg.byteAt(e) != (u8)39)
                e = e + (u32)1;
            if (e >= msg.byteLength() || e == b)
                return msg;
            String* name = msg.substringBytes(b, e - b);
            String* v = (String*)_hiddenHints.get((Hashable*)name);
            if (v == (String*)0)
                return msg;
            u32 tab = v.byteIndexOf(String.withCString("\t"));
            String* file = v.substringBytes((u32)0, tab);
            String* out = String.withString(msg);
            // A file the library was built with as private (--private): no
            // import reaches it.
            if (file.equals(String.withCString("<private>")))
                {
                out.appendCString(": ");
                out.append(name);
                out.appendCString(" is private to ");
                out.append(v.substringFromByte(tab + (u32)1));
                return out;
                }
            out.appendCString(": ");
            out.append(name);
            out.appendCString(" is in ");
            out.append(file);
            out.appendCString(", which ");
            out.append(v.substringFromByte(tab + (u32)1));
            out.appendCString(" uses privately; #import \"");
            out.append(file);
            out.appendCString("\" to use it here");
            return out;
            }
        return msg;
        }

    // Whether a record is one this unit does not see.
    bool hides(JsonVal* r, u8* key)
        {
        String* n = r.memberStr(key);
        return n != (String*)0 && _hidden.contains((Hashable*)n);
        }

    static void setNeedsV2(bool b)
        {
        gIfaceNeedsV2 = b;
        }
    static IfaceImport* read(String* path)
        {
        // A `.wasm` LIBRARY carries its interface inside itself, so there is no
        // side file to go missing — read the section rather than the file.
        //
        // The CONTAINER is told from the file's own magic, not its name, in
        // the reference's order: an arm64 library written as `libFoo.so` is
        // a Mach-O file, and keying on the extension sent it to the ELF
        // reader, which found nothing — so the client compiled with no
        // interface and failed far away, on the first use of a class, with
        // "unsupported: assignment target" (bug 583).
        String* text = IfaceImport.ifaceText(path);
        if (text == 0)
            return (IfaceImport*)0;
        JsonVal* root = IfaceImport.ifaceRoot(path);
        if (root == 0 || root.kind() != (u8)5)
            return (IfaceImport*)0;
        // The interface format version: v2 since the compact object header
        // (a fourth vtable header word, an 8-byte instance header), v3 since
        // an xc variadic takes its tail through a pointer to its caller's pack
        // area (#1315), on every target. A library built by an earlier xcc
        // would pass or read its variadic arguments the old way and is
        // refused; a newer format is refused too. As the reference.
        JsonVal* ver = root.member((u8*)"ifaceVersion");
        i64 v = ver == 0 ? (i64)0 : ver.asNum();
        if (v != (i64)3)
            {
            if (v > (i64)3)
                Stdio.printf("xcc: error: '%s' carries interface format v%lld, serialised by a newer "
                             "xcc than this one (reads v3) — upgrade the compiler or rebuild the "
                             "library with this one\n", path.cString(), v);
            else
                Stdio.printf("xcc: error: '%s' carries interface format v%lld, from an xcc that "
                             "passed variadic arguments the old way (this one reads v3) — rebuild "
                             "the library with this compiler\n", path.cString(), v < (i64)1 ? (i64)1 : v);
            Process.exit((i32)1);
            return (IfaceImport*)0;
            }
        // A v3 interface from an xcc that did not record `throws` (#1438): its
        // throwing functions would be called as plain ones, so it is refused.
        if (!root.memberBool((u8*)"throwsKnown"))
            {
            Stdio.printf("xcc: error: '%s' carries an interface from an xcc that did not record which "
                         "functions throw (#1438) — rebuild the library with this compiler\n", path.cString());
            Process.exit((i32)1);
            return (IfaceImport*)0;
            }
        IfaceImport* im = new IfaceImport();
        im._text = text;
        im._source = path.lastPathComponent();
        im._hidden = IfaceImport.hiddenStd(root, text);
        im._classStamps = IfaceImport.classLayoutSymbols(root);
        im._classParents = IfaceImport.classParentNames(root);
        IfaceImport.noteHidden(root, im._hidden, im._source);
        // Types first: a class field, a method signature or a function may name
        // an imported struct, enum or alias, and every one of them must exist
        // before anything that uses it.
        im.readTypedefs(root.member((u8*)"typedefs"));
        im.readEnums(root.member((u8*)"enums"));
        im.readStructs(root.member((u8*)"structs"));
        im.readClasses(root.member((u8*)"classes"));
        im.readCategories(root.member((u8*)"categories"));
        im.readProtocols(root.member((u8*)"protocols"));
        im.readFunctions(root.member((u8*)"functions"));
        im.readGlobals(root.member((u8*)"globals"), root.memberBool((u8*)"globalsExported"));
        im.readBlocks(root.member((u8*)"blocks"));
        im.readSlots(root);
        // The standard-library files the unit takes from this library: all
        // each declares, from `bindableDecls`, as the library's own (#1762).
        Array* tk = IfaceImport.takenFrom(path);
        JsonVal* bd = tk.count() > (u32)0 ? root.member((u8*)"bindableDecls") : (JsonVal*)0;
        for (u32 f = (u32)0; bd != (JsonVal*)0 && f < tk.count(); f = f + (u32)1)
            {
            JsonVal* one = bd.member(((String*)tk.get(f)).cString());
            if (one == (JsonVal*)0)
                continue;
            im.readTypedefs(one.member((u8*)"typedefs"));
            im.readEnums(one.member((u8*)"enums"));
            im.readStructs(one.member((u8*)"structs"));
            im.readClasses(one.member((u8*)"classes"));
            im.readProtocols(one.member((u8*)"protocols"));
            im.readFunctions(one.member((u8*)"functions"));
            im.readGlobals(one.member((u8*)"globals"), one.memberBool((u8*)"globalsExported"));
            im.readBlocks(one.member((u8*)"blocks"));
            im.readSlots(one);
            }
        return im;
        }

    // One method record -> an nkMethodDecl with param kids and NO body.
    // A record's "access" (#943): an interface written before access levels
    // has none, and its members are public.
    static u8 accessOf(JsonVal* r)
        {
        String* a = r.memberStr((u8*)"access");
        if (a == 0)
            return (u8)ACC_NONE;
        if (a.equals(String.withCString("internal")))
            return (u8)ACC_INTERNAL;
        if (a.equals(String.withCString("protected")))
            return (u8)ACC_PROTECTED;
        if (a.equals(String.withCString("private")))
            return (u8)ACC_PRIVATE;
        return (u8)ACC_NONE;
        }

    Node* methodNode(JsonVal* m)
        {
        Node* md = Node.withName((u16)nkMethodDecl, m.memberStr((u8*)"name"));
        JsonVal* rets = IfaceImport.returnsOf(m);
        String* rt = (rets != 0 && rets.count() > (u32)0)
                         ? rets.at((u32)0).asStr()
                         : String.withCString("void");
        md.setOp(String.withString(rt));
        if (m.memberBool((u8*)"static"))
            md.addFlag((u32)NF_STATIC);
        if (m.memberBool((u8*)"varargs"))
            md.addFlag((u32)NF_VARARGS);
        if (m.memberBool((u8*)"optional"))
            md.addFlag((u32)NF_OPTIONAL);
        if (m.memberBool((u8*)"chain"))
            md.addFlag((u32)NF_CHAINM);
        // A category's method on an imported class (2026-11-01): exported only
        // when final, so a client calls its symbol directly and cannot override it.
        if (m.memberBool((u8*)"final"))
            md.addFlag((u32)NF_FINAL);
        // Returns its class by value: the library decided it from the body.
        if (m.memberBool((u8*)"byValue"))
            md.addFlag((u32)NF_BYVALUE);
        if (m.memberBool((u8*)"throws"))
            md.addFlag((u32)NF_THROWS);
        if (m.memberBool((u8*)"secretResult"))   // `secret:` (#1605)
            md.addSrc((u32)SRC_SECRET);
        md.setAccess(IfaceImport.accessOf(m));          // #943; none = public
        notePure(m);
        noteOwnIdx(m);
        // `:operator(pattern)`: "<shape> <names…>".
        String* opPat = m.memberStr((u8*)"operator");
        if (opPat != 0 && opPat.byteLength() > (u32)0)
            md.setOpPat(String.withString(opPat));
        // `:precedence(...)`: its spec (">*,right").
        String* opPrec = m.memberStr((u8*)"precedence");
        if (opPrec != 0 && opPrec.byteLength() > (u32)0)
            md.setOpPrec(String.withString(opPrec));
        md.addFlag((u32)NF_EXTERNAL);
        JsonVal* ps = m.member((u8*)"params");
        if (ps != 0)
            {
            for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
                {
                JsonVal* p = ps.at(i);
                String* pn = p.memberStr((u8*)"name");
                Node* pd = Node.withName((u16)nkParam,
                                         (pn == 0 || pn.byteLength() == (u32)0) ? String.withCString("-") : pn);
                pd.setOp(String.withString(IfaceImport.spellingOf(p)));
                if (p.memberBool((u8*)"secret"))   // `secret:` (#1605)
                    pd.addSrc((u32)SRC_SECRET);
                md.add(pd);
                }
            }
        return md;
        }

    void readClasses(JsonVal* cs)
        {
        if (cs == 0)
            return;
        for (u32 i = (u32)0; i < cs.count(); i = i + (u32)1)
            {
            JsonVal* c = cs.at(i);
            if (hides(c, (u8*)"name"))
                continue;
            Node* cd = Node.withName((u16)nkClassDecl, c.memberStr((u8*)"name"));
            String* parent = c.memberStr((u8*)"parent");
            cd.setOp((parent == 0 || parent.byteLength() == (u32)0)
                         ? String.withCString("-")
                         : String.withString(parent));
            String* protos = String.withCString("");
            JsonVal* pl = c.member((u8*)"protocols");
            if (pl != 0)
                {
                for (u32 j = (u32)0; j < pl.count(); j = j + (u32)1)
                    {
                    if (protos.byteLength() > (u32)0)
                        protos.appendByte((u8)',');
                    protos.append(pl.at(j).asStr());
                    }
                }
            cd.setExtra(protos.byteLength() > (u32)0 ? protos : String.withCString("-"));
            cd.addFlag((u32)NF_EXTERNAL);
            // Instantiated where it is defined: no static-init guard for it
            // here. As the reference.
            if (c.memberBool((u8*)"instantiated"))
                cd.setUsedByNew();
            // Its library defines its $dealloc (#1707).
            if (c.memberBool((u8*)"dealloc"))
                cd.setHasDealloc();
            JsonVal* ivs = c.member((u8*)"ivars");
            if (ivs != 0)
                {
                for (u32 j = (u32)0; j < ivs.count(); j = j + (u32)1)
                    {
                    JsonVal* v = ivs.at(j);
                    Node* vd = Node.withName((u16)nkVariableDecl, v.memberStr((u8*)"name"));
                    vd.setOp(String.withString(IfaceImport.spellingOf(v)));
                    vd.addFlag((u32)NF_EXTERNAL);
                    vd.setAccess(IfaceImport.accessOf(v));      // #943; none = public
                    vd.setReadonly(v.memberBool((u8*)"readonly"));
                    cd.add(vd);
                    }
                }
            // Its public static fields (#1991), each the library's global, as
            // `Class.field`. An interface written before them has none.
            JsonVal* sfs = c.member((u8*)"statics");
            if (sfs != 0)
                for (u32 j = (u32)0; j < sfs.count(); j = j + (u32)1)
                    {
                    JsonVal* v = sfs.at(j);
                    Node* vd = Node.withName((u16)nkVariableDecl, v.memberStr((u8*)"name"));
                    vd.setOp(String.withString(IfaceImport.spellingOf(v)));
                    vd.addFlag((u32)NF_STATIC);
                    vd.addFlag((u32)NF_EXTERNAL);
                    vd.setAccess((u8)ACC_PUBLIC);
                    cd.add(vd);
                    }
            JsonVal* ms = c.member((u8*)"methods");
            if (ms != 0)
                for (u32 j = (u32)0; j < ms.count(); j = j + (u32)1)
                    cd.add(methodNode(ms.at(j)));
            _decls.add((Object*)cd);
            }
        }

    // What the module added to classes it imported (2026-11-01): each record
    // becomes an external category on its host, merged by sema like any other
    // — so the host's own module must be imported too, which sema says when it
    // is not. As the reference.
    void readCategories(JsonVal* gs)
        {
        if (gs == 0)
            return;
        for (u32 i = (u32)0; i < gs.count(); i = i + (u32)1)
            {
            JsonVal* g = gs.at(i);
            if (hides(g, (u8*)"host"))
                continue;
            Node* cd = Node.withName((u16)nkClassDecl, g.memberStr((u8*)"host"));
            cd.setOp(String.withCString("-"));
            cd.setExtra(String.withCString("-"));
            cd.setCategory(String.withCString(""));
            cd.addFlag((u32)NF_EXTERNAL);
            JsonVal* ms = g.member((u8*)"methods");
            if (ms != 0)
                for (u32 j = (u32)0; j < ms.count(); j = j + (u32)1)
                    cd.add(methodNode(ms.at(j)));
            _decls.add((Object*)cd);
            }
        }

    // A library's structs are API as much as its classes: an interface whose
    // class has a struct field, or whose method returns one, named a type the
    // client did not have, and lowering gave up ("unsupported: type MRect")
    // even when the client never mentioned the struct. Rebuilt as the source
    // declared them; `packed` is carried, since the field offsets depend on it.
    void readStructs(JsonVal* ss)
        {
        if (ss == 0)
            return;
        for (u32 i = (u32)0; i < ss.count(); i = i + (u32)1)
            {
            JsonVal* sv = ss.at(i);
            if (hides(sv, (u8*)"name"))
                continue;
            String* nm = sv.memberStr((u8*)"name");
            if (nm == 0 || nm.byteLength() == (u32)0)
                continue;
            Node* st = Node.withName((u16)nkStructDecl, String.withString(nm));
            if (sv.memberBool((u8*)"packed"))
                st.addFlag((u32)NF_PACKED);
            st.addFlag((u32)NF_EXTERNAL);
            JsonVal* fs = sv.member((u8*)"fields");
            if (fs != 0)
                for (u32 j = (u32)0; j < fs.count(); j = j + (u32)1)
                    {
                    JsonVal* f = fs.at(j);
                    Node* fd = Node.withName((u16)nkVariableDecl, String.withString(f.memberStr((u8*)"name")));
                    fd.setOp(String.withString(f.memberStr((u8*)"type")));
                    st.add(fd);
                    }
            _decls.add((Object*)st);
            }
        }

    // Enums, with their members' values as the library resolved them.
    void readEnums(JsonVal* es)
        {
        if (es == 0)
            return;
        for (u32 i = (u32)0; i < es.count(); i = i + (u32)1)
            {
            JsonVal* ev = es.at(i);
            if (hides(ev, (u8*)"name"))
                continue;
            String* nm = ev.memberStr((u8*)"name");
            if (nm == 0 || nm.byteLength() == (u32)0)
                continue;
            Node* en = Node.withName((u16)nkEnumDecl, String.withString(nm));
            en.addFlag((u32)NF_EXTERNAL);
            JsonVal* ms = ev.member((u8*)"members");
            if (ms != 0)
                for (u32 j = (u32)0; j < ms.count(); j = j + (u32)1)
                    {
                    JsonVal* mv = ms.at(j);
                    Node* m = Node.withName((u16)nkEnumMember, String.withString(mv.memberStr((u8*)"name")));
                    JsonVal* v = mv.member((u8*)"value");
                    m.setNum(v != 0 ? (i64)v.asNum() : (i64)0);
                    m.setOp(String.withCString("v"));
                    en.add(m);
                    }
            _decls.add((Object*)en);
            }
        }

    // Plain `typedef <type> <alias>;` aliases.
    void readTypedefs(JsonVal* ts)
        {
        if (ts == 0)
            return;
        for (u32 i = (u32)0; i < ts.count(); i = i + (u32)1)
            {
            JsonVal* tv = ts.at(i);
            if (hides(tv, (u8*)"name"))
                continue;
            String* nm = tv.memberStr((u8*)"name");
            String* tg = tv.memberStr((u8*)"target");
            if (nm == 0 || nm.byteLength() == (u32)0 || tg == 0 || tg.byteLength() == (u32)0)
                continue;
            Node* td = Node.withName((u16)nkTypedefDecl, String.withString(nm));
            td.setOp(String.withString(tg));
            td.addFlag((u32)NF_EXTERNAL);
            _decls.add((Object*)td);
            }
        }

    void readProtocols(JsonVal* ps)
        {
        if (ps == 0)
            return;
        for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
            {
            JsonVal* p = ps.at(i);
            if (hides(p, (u8*)"name"))
                continue;
            Node* pd = Node.withName((u16)nkProtocolDecl, p.memberStr((u8*)"name"));
            pd.addFlag((u32)NF_EXTERNAL);
            JsonVal* ms = p.member((u8*)"methods");
            if (ms != 0)
                for (u32 j = (u32)0; j < ms.count(); j = j + (u32)1)
                    pd.add(methodNode(ms.at(j)));
            _decls.add((Object*)pd);
            }
        }

    void readFunctions(JsonVal* fs)
        {
        if (fs == 0)
            return;
        for (u32 i = (u32)0; i < fs.count(); i = i + (u32)1)
            {
            JsonVal* f = fs.at(i);
            if (hides(f, (u8*)"name"))
                continue;
            Node* fd = Node.withName((u16)nkFunctionDecl, f.memberStr((u8*)"name"));
            JsonVal* rets = IfaceImport.returnsOf(f);
            String* rt = (rets != 0 && rets.count() > (u32)0)
                             ? rets.at((u32)0).asStr()
                             : String.withCString("void");
            fd.setOp(String.withString(rt));
            if (f.memberBool((u8*)"varargs"))
                fd.addFlag((u32)NF_VARARGS);
            // …and a runtime library's C prototype (#566) is a C function, so
            // a variadic one takes its tail as C does, not through a pack.
            if (f.memberBool((u8*)"extern") || f.memberBool((u8*)"proto"))
                fd.addFlag((u32)NF_EXTERN);
            if (f.memberBool((u8*)"byValue"))
                fd.addFlag((u32)NF_BYVALUE);
            if (f.memberBool((u8*)"throws"))
                fd.addFlag((u32)NF_THROWS);
            if (f.memberBool((u8*)"secretResult"))   // `secret:` (#1605)
                fd.addSrc((u32)SRC_SECRET);
            notePure(f);
            noteOwnIdx(f);
            noteOwnIdxNamed(f);
            fd.addFlag((u32)NF_EXTERNAL);
            JsonVal* ps = f.member((u8*)"params");
            if (ps != 0)
                {
                for (u32 j = (u32)0; j < ps.count(); j = j + (u32)1)
                    {
                    JsonVal* p = ps.at(j);
                    String* pn = p.memberStr((u8*)"name");
                    Node* pd = Node.withName((u16)nkParam,
                                             (pn == 0 || pn.byteLength() == (u32)0) ? String.withCString("-") : pn);
                    pd.setOp(String.withString(IfaceImport.spellingOf(p)));
                    if (p.memberBool((u8*)"secret"))   // `secret:` (#1605)
                        pd.addSrc((u32)SRC_SECRET);
                    fd.add(pd);
                    }
                }
            _decls.add((Object*)fd);
            }
        }

    void readSlots(JsonVal* root)
        {
        String* ct = root.memberStr((u8*)"classTable");
        if (ct != (String*)0 && ct.byteLength() > (u32)0)
            _classTab = String.withString(ct);
        String* ab = root.memberStr((u8*)"abi");
        if (ab != (String*)0 && ab.byteLength() > (u32)0)
            _abi = String.withString(ab);
        JsonVal* ms = root.member((u8*)"methodSlots");
        if (ms != 0 && ms.kind() == (u8)5)
            {
            Array* classNames = new Array();
            JsonVal* cs = root.member((u8*)"classes");
            for (u32 i = (u32)0; _hidden.count() > (u32)0 && cs != (JsonVal*)0 && i < cs.count(); i = i + (u32)1)
                if (cs.at(i).memberStr((u8*)"name") != (String*)0)
                    classNames.add((Object*)cs.at(i).memberStr((u8*)"name"));
            for (u32 i = (u32)0; i < ms._keys.count(); i = i + (u32)1)
                {
                // Not a hidden class's (#1674): a class of the unit's own of
                // that name numbers its own slots.
                if (_hidden.count() > (u32)0)
                    {
                    String* owner = IfaceImport.slotOwner((String*)ms._keys.get(i), classNames);
                    if (owner != (String*)0 && _hidden.contains((Hashable*)owner))
                        continue;
                    }
                JsonVal* v = (JsonVal*)ms._items.get(i);
                _methodSlots.set((Hashable*)(String*)ms._keys.get(i),
                                 (Object*)Number.withU32((u32)v.asNum()));
                }
            }
        // Absent in an interface written before 091 — an older library simply
        // supplies no assumption, which is the pre-fix behaviour and not an
        // error. Nothing here can tell the difference between "no ambient
        // classes" and "written by an older compiler", and neither needs a
        // diagnosis: a client that adopts nothing is exactly where it was.
        // libRuntime's classes for plugin hosts and their plugins (#1853): their
        // slots are adopted by such a unit alone; any other numbers its own
        // copies' slots, as before.
        Array* forPlugins = new Array();
        JsonVal* pc = _pluginUnit ? (JsonVal*)0 : root.member((u8*)"pluginSharedClasses");
        for (u32 i = (u32)0; pc != (JsonVal*)0 && i < pc.count(); i = i + (u32)1)
            if (pc.at(i).asStr() != (String*)0)
                forPlugins.add((Object*)pc.at(i).asStr());
        JsonVal* as = root.member((u8*)"ambientSlots");
        if (as != 0 && as.kind() == (u8)5)
            {
            for (u32 i = (u32)0; i < as._keys.count(); i = i + (u32)1)
                {
                if (forPlugins.count() > (u32)0 && IfaceImport.slotOwner((String*)as._keys.get(i), forPlugins) != (String*)0)
                    continue;
                JsonVal* v = (JsonVal*)as._items.get(i);
                _ambientSlots.set((Hashable*)(String*)as._keys.get(i),
                                  (Object*)Number.withU32((u32)v.asNum()));
                }
            }
        JsonVal* ps = root.member((u8*)"protocolSlots");
        if (ps != 0 && ps.kind() == (u8)5)
            {
            for (u32 i = (u32)0; i < ps._keys.count(); i = i + (u32)1)
                {
                if (_hidden.contains((Hashable*)(String*)ps._keys.get(i)))
                    continue;
                bool forPlugin = false;
                for (u32 q = (u32)0; q < forPlugins.count(); q = q + (u32)1)
                    if (((String*)forPlugins.get(q)).equals((String*)ps._keys.get(i)))
                        forPlugin = true;
                if (forPlugin)
                    continue;
                JsonVal* pv = (JsonVal*)ps._items.get(i);
                Map* inner = new Map();
                if (pv.kind() == (u8)5)
                    {
                    for (u32 j = (u32)0; j < pv._keys.count(); j = j + (u32)1)
                        {
                        JsonVal* v = (JsonVal*)pv._items.get(j);
                        inner.set((Hashable*)(String*)pv._keys.get(j),
                                  (Object*)Number.withU32((u32)v.asNum()));
                        }
                    }
                _protoSlots.set((Hashable*)(String*)ps._keys.get(i), (Object*)inner);
                }
            }
        }
    }
