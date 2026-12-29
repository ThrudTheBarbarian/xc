// LlvmRead.xc — the C path's reader: LLVM IR text, as clang writes it for C
// before LLVM's own passes (`clang -O1 -Xclang -disable-llvm-passes -S
// -emit-llvm`), to an IRModule.
// =========================================================================
//
// cpp-front-end.md, "The C path". clang compiles C; xcc reads what clang
// made of it and finds the loops to make par blocks of. Read before LLVM's
// passes the IR has the shape xc's own lowering gives its optimiser: every
// local an alloca (here a pinned slot, which xc's mem2reg promotes), loops
// tested at the top, counters in their own width.
//
// The subset is what clang emits for plain C: the integer and float scalar
// types and ptr; alloca, load, store, getelementptr over a scalar or an
// array of scalars, the arithmetic, icmp, fcmp, select, the casts, phi, br,
// ret, and calls (to a C function, or an llvm.* intrinsic this file knows).
// A function that uses anything else is not read: `why()` says what, and the
// caller leaves the function to clang.
//
// LLVM's pointers are opaque (`ptr`). xc's are typed, so a pointer is read
// as Ptr(U8) and given its element type where it is used: a getelementptr,
// a load or a store casts it (Bitcast) to the type it addresses.
//
// `half` and `bfloat` (C's _Float16 and __bf16) are xc's f16 and bf16: a U16
// holding the pattern. Their arithmetic, comparisons and conversions are calls
// of FloatPack.xc (which the driver lowers into the module first), each
// operation worked in f32 and rounded once, as xc's own lowering does. A
// function takes and returns one as C passes it, the pattern in the low half
// of an F32 (the carrier the C ABI's FP register holds), its symbol marking
// each such parameter `half_<i>` and the result `half_ret`.

#import "Foundation.xc"
#import <Ir>
#import "IrDefs.xc"
#import <FloatEncoding>

class LlvmReader
    {
    IRModule* _m;
    String* _why;           // the first construct a function used that is not read; 0 when all were
    Map* _globals;          // "@name" -> its symbol name in the module
    Map* _localNames;       // "@name" -> 1: internal or private in clang's IR (noteLocalNames)
    String* _modTag;        // `$m<hash>`, this file's suffix for those names
    Map* _globalElem;       // "@name" -> the IR type an AddrOf of it addresses (the element of an array)
    Map* _cpage;            // "@name" -> its bytes: a numeric array clang's half gives pages of its own (gpu-globals)
    Map* _negOf;            // a value read from `fneg x` -> x
    Map* _fconstHex;        // a float constant's value -> its double's bits, 16 hex digits (operand)
    Map* _retTy;            // "@name" -> the function's IR return type
    bool _sawZext;          // the last skipAttrs() passed a `zeroext`
    bool _sawSret;          // ... or an `sret(T)`: the hidden result pointer
    IRValue* _sretParam;    // the function's sret parameter, which it returns
    Array* _zxParams;       // a function's zeroext parameters: name, value
    Array* _halfParams;     // a function's half / bfloat parameters: name, carrier value
    bool _retHalf;          // the function returns a half or bfloat, as its carrier
    Map* _aggParams;        // a function's [N x iK] parameters: name -> Array of its N values
    bool _readHandlers;     // read invoke / landingpad / resume (a target whose back end writes their tables)
    IRInsn* _pendingInvoke; // an invoke whose `to label … unwind label …` line comes next
    IRInsn* _lastPad;       // the landing pad whose clause lines follow
    Array* _invokeAfter;    // what the invoke's reading added after its call: the normal block's first work
    Map* _defined;          // "@name" -> 1 for a function defined in this file
    u32 _strN;
    u32 _ptrBytes;   // a pointer's size and alignment, from the IR's target datalayout (8 unless it says p:32)
    bool _bigEndian; // the IR's target datalayout says E: an odd-width integer's pieces go high bytes first
    String* _path;          // the C file, for source lines (0: none)
    u32 _fileId;
    Map* _locs;             // "!N" -> Number@ line << 32 | column, from the DILocations
    Map* _structs;          // "%struct.X" -> "Agg(<layout id>)"
    Map* _pairTys;          // a two-word result's LLVM type -> "Agg(<layout id>)"
    Map* _litTys;           // a literal struct's LLVM type -> "Agg(<layout id>)"
    Array* _retPair;        // the function's two-word result: its parts' IR types, else 0
    bool _sawByval;         // skipAttrs met `byval(T)`: T's text in _byvalTy
    String* _byvalTy;
    u32 _sawAlign;          // skipAttrs met `align N`: N, else 0
    bool _sysv;             // the target is x86-64 System V (byval read)
    Array* _byvalParams;    // a function's byval parameters: name, its slot, its value
    bool _pairRegs;         // the target returns a two-word aggregate in two registers
    Map* _packedIds;        // layout id -> 1 for a packed struct (`<{ ... }>`): no padding, aligned 1
    bool _cabiAll;          // every function through the C ABI (clang's object calls them, or they its)
    bool _split;            // clang compiles the rest: globals are its, and a function not read stays its
    bool _fuseMulAdd;       // llvm.fmuladd is fused (arm64), as GCC and clang fuse C there
    Map* _declOf;           // "@name" -> the `declare` line for a function this file defined
    Array* _readFns;        // "@name"s of the functions read (xcc compiles them)
    Array* _unread;         // "@name"s of the functions not read (clang compiles them)

    // Per function.
    IRFunc* _fn;
    IRBlock* _blk;
    IRValue* _mem;
    Map* _vals;             // "%name" -> IRValue@
    Map* _pins;             // "%name" -> IRPinned@ (an alloca)
    Map* _blocks;           // label -> IRBlock@
    Map* _blockNames;       // the IR names given (blockNamed)
    Array* _swEdges;        // (switch's block, chain block, target) triples (readSwitch)
    Map* _noInlineGroups;   // `#N` -> its line, for each attribute group with noinline
    // The struct-path TBAA tags (`!N`) that mark a load of a std::vector's
    // begin pointer (vectorBeginTags): such a Load is marked vecBegin.
    Map* _vecTags;
    String* _full;          // the instruction's whole line, its metadata too (readInsn)
    u32 _pinOff;

    // The line being read, and where in it.
    String* _s;
    u32 _p;

    void init(void)
        {
        _globals = new Map();
        _globalElem = new Map();
        _cpage = new Map();
        _negOf = new Map();
        _fconstHex = new Map();
        _retTy = new Map();
        _defined = new Map();
        _structs = new Map();
        _pairTys = new Map();
        _litTys = new Map();
        _packedIds = new Map();
        _declOf = new Map();
        _readFns = new Array();
        _unread = new Array();
        _unreadWhy = new Array();
        _msvc = false;
        _strN = (u32)0;
        }

    String* why(void)
        {
        return _why;
        }

    // The C file the IR came from: its instructions then carry its lines
    // (clang's -gline-tables-only), as -g puts them on xc's, which is how
    // the outliner tells the program's loops from the library's.
    void setPath(String* p)
        {
        _path = p;
        }
    void setCabiAll(bool b)
        {
        _cabiAll = b;
        }

    // The names clang's IR (all of it, `text`) gives internal or private
    // linkage: both halves of the split reach them, so they are external in
    // each object, and two files' (a `static` helper, a string `@.str`) would
    // meet in a program of several. Each gets this file's suffix
    // (`$m<hash of its path>`) on both sides (symFor, renamed).
    // A file's suffix for the names kept to it: `$m` and a hash of its path
    // (FNV-1a), the same wherever the file is compiled from that path.
    static String* modTagFor(String* path)
        {
        u32 h = (u32)$811C9DC5;
        String* key = path != (String*)0 ? path : String.withCString("");
        for (u32 i = (u32)0; i < key.byteLength(); i = i + (u32)1)
            h = (h ^ (u32)key.byteAt(i)) * (u32)16777619;
        return String.withFormat("$m%08x", h);
        }

    void noteLocalNames(String* text)
        {
        _localNames = new Map();
        _modTag = LlvmReader.modTagFor(_path);
        Array* lines = text.splitOnByte((u8)10);
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            bool def = l.hasPrefix(String.withCString("define "));
            if (!def && !l.hasPrefix(String.withCString("@")))
                continue;
            u32 at = l.indexOfByte((u8)'@');
            if (at == (u32)$FFFFFFFF)
                continue;
            // The name: to its end (a quoted one to its closing quote).
            u32 e = at + (u32)1;
            if (e < l.byteLength() && l.byteAt(e) == (u8)'"')
                {
                e = e + (u32)1;
                while (e < l.byteLength() && l.byteAt(e) != (u8)'"')
                    e = e + (u32)1;
                e = e + (u32)1;
                }
            else
                while (e < l.byteLength() && l.byteAt(e) != (u8)'(' && l.byteAt(e) != (u8)' ' && l.byteAt(e) != (u8)',')
                    e = e + (u32)1;
            String* nm = l.substringBytes(at, e - at);
            // The linkage: before the name on a define line, after `=` on a global's.
            String* head = def ? l.substringBytes((u32)0, at) : l.substringFromByte(e);
            if (!def)
                {
                u32 eq = head.byteIndexOf(String.withCString("= "));
                head = eq != String.notFound() ? head.substringFromByte(eq) : head;
                Array* ws = head.splitOnByte((u8)' ');
                head = ws.count() > (u32)1 ? String.withFormat(" %s ", ((String*)ws.get((u32)1)).cString()) : String.withCString("");
                }
            if (head.contains(String.withCString(" internal ")) || head.contains(String.withCString(" private ")))
                {
                _localNames.set((Hashable*)nm, (Object*)nm);
                // Its clang copy beside xcc's (Languages.takeFrom): the same.
                if (def && !nm.hasPrefix(String.withCString("@\"")))
                    {
                    String* twin = nm.appending(String.withCString("_xclib"));
                    _localNames.set((Hashable*)twin, (Object*)twin);
                    }
                }
            }
        }
    // Split: clang compiles what this file does not take. Every function
    // goes through the C ABI, the globals are clang's (here, references to
    // its), and a function that is not read is left to clang rather than
    // stopping the build.
    // C fuses the multiply-adds clang marks (llvm.fmuladd, its default
    // -ffp-contract=on) on every target, as GCC and clang do; -fgoal=accuracy
    // asks clang for none (owner, 2026-11-09).
    // C++ exception handlers (option (a) phase 2): invoke, landingpad and
    // resume read into Invoke, LandingPad + EhSelector and Resume, for a back
    // end that writes the call-site and action tables. Off, a function with
    // one is not read (the C++ row leaves it to clang).
    void setReadHandlers(bool b)
        {
        _readHandlers = b;
        }

    void setFuseMulAdd(bool b)
        {
        _fuseMulAdd = b;
        }

    void setSplit(bool b)
        {
        _split = b;
        _cabiAll = _cabiAll || b;
        }
    Array* unread(void)
        {
        return _unread;
        }
    Array* readFunctions(void)
        {
        return _readFns;
        }

    // The module, or 0 when the text is not LLVM IR this file reads.
    static IRModule* readText(String* text, LlvmReader* r)
        {
        return r.read(text);
        }

    IRModule* read(String* text)
        {
        IRModule* m = new IRModule();
        m.setName(String.withCString("c"));
        return readInto(text, m);
        }

    // The C program's functions and globals added to m (a module lowered
    // from xc: the par runtime, for the outliner's blocks).
    // The TBAA access tags `!N = !{!B, !S, i64 0}` whose base type node !B is
    // a std::vector's own: libc++'s `_ZTSNSt3__16vectorI...` or libstdc++'s
    // `_ZTSNSt12_Vector_baseI..._Vector_impl_dataE`, three pointer fields at
    // offsets 0, 8 and 16 (begin, end, end of storage) and nothing else. A load
    // with such a tag reads a vector's begin; any other spelling or shape is
    // not taken (#705).
    static Map* vectorBeginTags(Array* lines)
        {
        Map* md = new Map();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() < (u32)4 || l.byteAt((u32)0) != (u8)'!' || l.byteAt((u32)1) < (u8)'0' || l.byteAt((u32)1) > (u8)'9')
                continue;
            u32 eq = l.byteIndexOf(String.withCString(" = "));
            if (eq == String.notFound())
                continue;
            md.set((Hashable*)l.substringBytes((u32)0, eq), (Object*)l.substringFromByte(eq + (u32)3));
            }
        Map* tags = new Map();
        Array* keys = md.allKeys();
        for (u32 i = (u32)0; i < keys.count(); i = i + (u32)1)
            {
            String* k = (String*)keys.get(i);
            String* v = (String*)md.get((Hashable*)k);
            // `!{!B, !S, i64 0}`
            if (!v.hasPrefix(String.withCString("!{!")) || !v.hasSuffix(String.withCString(", i64 0}")))
                continue;
            Array* parts = v.substringBytes((u32)2, v.byteLength() - (u32)3).splitOnByte((u8)',');
            if (parts.count() != (u32)3)
                continue;
            String* base = (String*)md.get((Hashable*)((String*)parts.get((u32)0)).trimmed());
            if (base == (String*)0 || !LlvmReader.vectorShape(base, md))
                continue;
            tags.set((Hashable*)k.substringFromByte((u32)1), (Object*)k);
            }
        return tags;
        }

    // A TBAA struct node that is a std::vector's: `!{!"<name>", !S, i64 0,
    // !S, i64 8, !S, i64 16}`, one member type thrice, name as above. Older
    // libc++ (Xcode 16's) keeps the end of storage in a compressed pair with
    // the allocator: its third member is then `__compressed_pair<T*, ...>`,
    // whose element at 0 is `__compressed_pair_elem<T*, 0, ...>` holding !S
    // at 0. Taken too: begin and end are where they are in the newer one.
    static bool vectorShape(String* v, Map* md)
        {
        if (!v.hasPrefix(String.withCString("!{!\"")))
            return false;
        u32 q = LlvmReader.byteAfter(v, (u8)'"', (u32)4);
        if (q == (u32)$FFFFFFFF)
            return false;
        String* name = v.substringBytes((u32)4, q - (u32)4);
        bool libcxx = name.hasPrefix(String.withCString("_ZTSNSt3__16vectorI"));
        bool libstdcxx = name.hasPrefix(String.withCString("_ZTSNSt12_Vector_baseI"))
                         && name.hasSuffix(String.withCString("17_Vector_impl_dataE"));
        if (!libcxx && !libstdcxx)
            return false;
        Array* f = v.substringBytes(q + (u32)1, v.byteLength() - q - (u32)2).splitOnByte((u8)',');
        // "", " !S", " i64 0", " !S", " i64 8", " !S", " i64 16"
        if (f.count() != (u32)7 || ((String*)f.get((u32)0)).trimmed().byteLength() != (u32)0)
            return false;
        String* m = ((String*)f.get((u32)1)).trimmed();
        String* third = ((String*)f.get((u32)5)).trimmed();
        bool capOk = third.equals(m)
                     || (libcxx && LlvmReader.holdsAtZero(md, third, String.withCString("_ZTSNSt3__117__compressed_pairIP"))
                         && LlvmReader.holdsAtZero(md, LlvmReader.firstMember(md, third),
                                                   String.withCString("_ZTSNSt3__122__compressed_pair_elemIP"))
                         && LlvmReader.firstMember(md, LlvmReader.firstMember(md, third)).equals(m));
        return ((String*)f.get((u32)3)).trimmed().equals(m) && capOk
               && ((String*)f.get((u32)2)).trimmed().equals(String.withCString("i64 0"))
               && ((String*)f.get((u32)4)).trimmed().equals(String.withCString("i64 8"))
               && ((String*)f.get((u32)6)).trimmed().equals(String.withCString("i64 16"));
        }

    // Whether metadata node `ref` (`!N`) is a struct node `!{!"<prefix>...",
    // !M, i64 0}`: one member, at offset 0.
    static bool holdsAtZero(Map* md, String* ref, String* prefix)
        {
        if (ref == (String*)0)
            return false;
        String* v = (String*)md.get((Hashable*)ref);
        if (v == (String*)0 || !v.hasPrefix(String.withCString("!{!\"")) || !v.substringFromByte((u32)4).hasPrefix(prefix))
            return false;
        u32 q = LlvmReader.byteAfter(v, (u8)'"', (u32)4);
        if (q == (u32)$FFFFFFFF)
            return false;
        Array* f = v.substringBytes(q + (u32)1, v.byteLength() - q - (u32)2).splitOnByte((u8)',');
        return f.count() == (u32)3 && ((String*)f.get((u32)0)).trimmed().byteLength() == (u32)0
               && ((String*)f.get((u32)2)).trimmed().equals(String.withCString("i64 0"));
        }

    // The member node of a one-member struct node (holdsAtZero's !M), or "".
    static String* firstMember(Map* md, String* ref)
        {
        String* v = ref == (String*)0 ? (String*)0 : (String*)md.get((Hashable*)ref);
        if (v == (String*)0)
            return String.withCString("");
        u32 q = LlvmReader.byteAfter(v, (u8)'"', (u32)4);
        if (q == (u32)$FFFFFFFF)
            return String.withCString("");
        Array* f = v.substringBytes(q + (u32)1, v.byteLength() - q - (u32)2).splitOnByte((u8)',');
        return f.count() >= (u32)2 ? ((String*)f.get((u32)1)).trimmed() : String.withCString("");
        }

    IRModule* readInto(String* text, IRModule* m)
        {
        _m = m;
        Array* lines = text.splitOnByte((u8)10);
        // The target's pointer size, from `target datalayout = "...-p:32:32-..."`
        // (wasm32, #1092): a struct of pointers is laid out as clang laid it
        // out, so a field xcc reads is where clang's half wrote it.
        _ptrBytes = (u32)8;
        _bigEndian = false;
        for (u32 i = (u32)0; i < lines.count() && i < (u32)64; i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("target datalayout = \"")))
                continue;
            Array* parts = l.substringFromByte((u32)21).splitOnByte((u8)'-');
            for (u32 k = (u32)0; k < parts.count(); k = k + (u32)1)
                {
                String* pc = (String*)parts.get(k);
                if (pc.hasPrefix(String.withCString("p:32")) || pc.hasPrefix(String.withCString("p0:32")))
                    _ptrBytes = (u32)4;
                if (pc.equals(String.withCString("E")) || pc.equals(String.withCString("E\"")))
                    _bigEndian = true;
                }
            break;
            }
        // The attribute groups that say noinline (`attributes #3 = {
        // noinline ... }`): a function naming one is never inlined.
        _noInlineGroups = new Map();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("attributes #")) || !l.contains(String.withCString(" noinline ")))
                continue;
            u32 sp = LlvmReader.byteAfter(l, (u8)' ', (u32)11);
            if (sp != (u32)$FFFFFFFF)
                _noInlineGroups.set((Hashable*)l.substringBytes((u32)11, sp - (u32)11), (Object*)l);
            }
        _vecTags = LlvmReader.vectorBeginTags(lines);
        _locs = new Map();
        if (_path != (String*)0)
            {
            _fileId = IRDbg.fileIdForSourcePath(_path);
            for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
                {
                String* l = (String*)lines.get(i);
                if (!l.hasPrefix(String.withCString("!")))
                    continue;
                u32 at = l.indexOfByte((u8)'=');
                if (at == (u32)$FFFFFFFF || !l.substringFromByte(at).hasPrefix(String.withCString("= !DILocation(")))
                    continue;
                String* key = l.substringBytes((u32)0, at).trimmed();
                u32 line = numAfter(l, "line: ");
                u32 col = numAfter(l, "column: ");
                // 32 bits each: a line of a large file (SQLite's amalgamation
                // runs past 260,000) kept only its low 16 in a 16-bit half (#1556)
                _locs.set((Hashable*)key, (Object*)Number.withU64(((u64)line << (u64)32) | (u64)col));
                }
            }
        // The target: windows-msvc IR spells a volatile access as an atomic one.
        for (u32 i = (u32)0; i < lines.count() && !_msvc; i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("target triple")) && l.contains(String.withCString("windows-msvc")))
                _msvc = true;
            }
        // Two-word results in two registers: AAPCS64 (x0:x1) and System V
        // x86-64 (rax:rdx). Win64 returns over 8 bytes through a hidden
        // pointer, and the other targets are not checked: there a pair
        // result is not read.
        _pairRegs = false;
        _sysv = false;
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("target triple")))
                continue;
            bool arch = l.contains(String.withCString("\"aarch64")) || l.contains(String.withCString("\"arm64"))
                || l.contains(String.withCString("\"x86_64"));
            _pairRegs = arch && !l.contains(String.withCString("windows")) && !l.contains(String.withCString("win32"))
                && !l.contains(String.withCString("mingw")) && !l.contains(String.withCString("cygwin"));
            _sysv = _pairRegs && l.contains(String.withCString("\"x86_64"));
            break;
            }
        // Struct types first (a global or a function names them), then
        // globals and declarations: a function may use one defined below it.
        // A struct may hold one that LLVM prints after it (a nested struct):
        // the pass is repeated while it reads another.
        Array* structLines = new Array();
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("%")) && l.indexOfByte((u8)'=') != (u32)$FFFFFFFF)
                structLines.add((Object*)l);
            }
        u32 known = (u32)0 - (u32)1;
        while (_structs.count() != known)
            {
            known = _structs.count();
            for (u32 i = (u32)0; i < structLines.count(); i = i + (u32)1)
                {
                String* l = (String*)structLines.get(i);
                u32 sp = l.indexOfByte((u8)' ');
                String* nm = sp != (u32)$FFFFFFFF ? l.substringBytes((u32)0, sp) : l;
                if (_structs.get((Hashable*)nm) == (Object*)0)
                    readStruct(l);
                }
            }
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("@")))
                readGlobal(l);
            else if (l.hasPrefix(String.withCString("declare ")))
                readDeclare(l);
            else if (l.hasPrefix(String.withCString("define ")))
                readSignature(l, false);
            }
        u32 i = (u32)0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define ")))
                {
                i = i + (u32)1;
                continue;
                }
            u32 end = i + (u32)1;
            while (end < lines.count() && !((String*)lines.get(end)).equals(String.withCString("}")))
                end = end + (u32)1;
            readFunction(lines, i, end);
            i = end + (u32)1;
            }
        return _m;
        }

    // A float's 8 hex digits as the double's 16 (exact: a float widens to a
    // double without rounding), zero, subnormals, infinity and NaN included.
    static String* f32BitsAsF64Hex(String* h)
        {
        u32 b = (u32)0;
        for (u32 i = (u32)0; i < h.byteLength(); i = i + (u32)1)
            {
            u8 c = h.byteAt(i);
            u32 d = c >= (u8)'0' && c <= (u8)'9' ? (u32)(c - (u8)'0')
                    : (c >= (u8)'a' && c <= (u8)'f' ? (u32)(c - (u8)'a') + (u32)10 : (u32)(c - (u8)'A') + (u32)10);
            b = (b << (u32)4) | (d & (u32)15);
            }
        u64 sign = (u64)(b >> (u32)31) << (u64)63;
        u32 e = (b >> (u32)23) & (u32)$FF;
        u64 m = (u64)(b & (u32)$7FFFFF);
        u64 dbits = sign;
        if (e == (u32)$FF)
            dbits = sign | ((u64)$7FF << (u64)52) | (m << (u64)29);
        else if (e != (u32)0)
            dbits = sign | ((u64)(e + (u32)896) << (u64)52) | (m << (u64)29);
        else if (m != (u64)0)
            {
            // A subnormal float is a normal double: shift its leading one out.
            i32 ex = (i32)-126;
            while ((m & (u64)$800000) == (u64)0)
                {
                m = m << (u64)1;
                ex = ex - (i32)1;
                }
            m = m & (u64)$7FFFFF;
            dbits = sign | ((u64)(ex + (i32)1023) << (u64)52) | (m << (u64)29);
            }
        String* out = new String();
        u8* digits = "0123456789ABCDEF";
        for (i32 sh = (i32)60; sh >= (i32)0; sh = sh - (i32)4)
            out.appendByte(digits[(u32)((dbits >> (u64)sh) & (u64)15)]);
        return out;
        }

    static u32 numAfter(String* l, u8* key)
        {
        String* k = String.withCString(key);
        for (u32 i = (u32)0; i + k.byteLength() <= l.byteLength(); i = i + (u32)1)
            {
            bool same = true;
            for (u32 j = (u32)0; j < k.byteLength() && same; j = j + (u32)1)
                same = l.byteAt(i + j) == k.byteAt(j);
            if (!same)
                continue;
            u32 n = (u32)0;
            for (u32 j = i + k.byteLength(); j < l.byteLength() && l.byteAt(j) >= (u8)'0' && l.byteAt(j) <= (u8)'9'; j = j + (u32)1)
                n = n * (u32)10 + (u32)(l.byteAt(j) - (u8)'0');
            return n;
            }
        return (u32)0;
        }

    // The line's `!dbg !N` as the current source position (or none).
    void lineOf(String* l)
        {
        IRDbg.clearCurrent();
        if (_path == (String*)0)
            return;
        String* k = String.withCString("!dbg !");
        for (u32 i = (u32)0; i + k.byteLength() <= l.byteLength(); i = i + (u32)1)
            {
            bool same = true;
            for (u32 j = (u32)0; j < k.byteLength() && same; j = j + (u32)1)
                same = l.byteAt(i + j) == k.byteAt(j);
            if (!same)
                continue;
            u32 e = i + k.byteLength();
            while (e < l.byteLength() && l.byteAt(e) >= (u8)'0' && l.byteAt(e) <= (u8)'9')
                e = e + (u32)1;
            Number* loc = (Number*)_locs.get((Hashable*)l.substringBytes(i + (u32)5, e - i - (u32)5));
            if (loc != (Number*)0)
                IRDbg.setCurrent(_fileId, (u32)(loc.asU64() >> (u64)32), (u32)(loc.asU64() & (u64)$FFFFFFFF));
            return;
            }
        }

    // The IR clang is to compile, split: each function this file read is
    // a declaration; nothing is internal (xcc's object and clang's reach each
    // other's symbols); a global renamed here (`@.str` is `@cg_1`) is
    // renamed there.
    String* rest(String* text)
        {
        Array* lines = text.splitOnByte((u8)10);
        String* out = new String();
        // The functions read, as a set (#335): a scan per `define` made this
        // O(functions^2) on a large C file.
        Map* readSet = new Map();
        for (u32 k = (u32)0; k < _readFns.count(); k = k + (u32)1)
            readSet.set((Hashable*)_readFns.get(k), _readFns.get(k));
        u32 i = (u32)0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("define ")))
                {
                // The name is the first `@` on the line, however many words
                // come before it: this stepped at most 16 characters, and
                // `define dso_local double @work` (clang for windows-msvc) puts
                // it at 24, so every function xcc read stayed defined in
                // clang's half too and the program called clang's copy.
                at(l);
                String* name = (String*)0;
                u32 atSign = l.indexOfByte((u8)'@');
                if (atSign != (u32)$FFFFFFFF)
                    {
                    _p = atSign;
                    name = word();
                    }
                bool isRead = name != (String*)0 && readSet.get((Hashable*)name) != (Object*)0;
                if (isRead)
                    {
                    out.append(renamed((String*)_declOf.get((Hashable*)name)));
                    out.appendCString("\n");
                    while (i < lines.count() && !((String*)lines.get(i)).equals(String.withCString("}")))
                        i = i + (u32)1;
                    i = i + (u32)1;
                    continue;
                    }
                }
            // An alias of a function xcc read: clang's half cannot alias the
            // declaration left in its place (wasi's `@__main_void = alias
            // @main`, which only wasi's own start-up code calls, #1092).
            if (l.hasPrefix(String.withCString("@")) && l.contains(String.withCString(" alias ")))
                {
                u32 last = (u32)$FFFFFFFF;
                for (u32 q = (u32)0; q < l.byteLength(); q = q + (u32)1)
                    if (l.byteAt(q) == (u8)'@') last = q;
                if (last != (u32)$FFFFFFFF && last > (u32)0)
                    {
                    at(l);
                    _p = last;
                    String* target = word();
                    if (target != (String*)0 && readSet.get((Hashable*)target) != (Object*)0)
                        {
                        i = i + (u32)1;
                        continue;
                        }
                    }
                }
            String* r = renamed(l);
            if (l.hasPrefix(String.withCString("define ")) || l.hasPrefix(String.withCString("@")))
                r = external(r);
            // A global of the Microsoft headers' kind (`linkonce_odr ...,
            // comdat`): clang's object is its one definition here, and a
            // renamed one no longer matches the comdat its name implied.
            if (l.hasPrefix(String.withCString("@")))
                r = LlvmReader.dropWord(LlvmReader.dropWord(r, " linkonce_odr "), ", comdat");
            if (l.hasPrefix(String.withCString("@")))
                {
                u32 sp = l.indexOfByte((u8)' ');
                Number* nb = sp != (u32)$FFFFFFFF ? (Number*)_cpage.get((Hashable*)l.substringBytes((u32)0, sp)) : (Number*)0;
                if (nb != (Number*)0)
                    r = LlvmReader.pagedGlobal(r, nb.asU32());
                }
            out.append(r);
            out.appendCString("\n");
            i = i + (u32)1;
            }
        return out;
        }

    // A global definition `... global [N x T] <init>, align A<rest>` laid out
    // on a 16 KB boundary and padded to whole 16 KB pages (gpu-globals):
    // `... global <{ [N x T], [P x i8] }> <{ [N x T] <init>, [P x i8]
    // zeroinitializer }>, align 16384<rest>`. The uses need no change: with
    // opaque pointers a GEP names its own source type. A line not of that
    // shape is returned as it is (the array is then copied, as before).
    static String* pagedGlobal(String* l, u32 bytes)
        {
        String* key = String.withCString(" global [");
        u32 g = l.byteIndexOf(key);
        if (g == String.notFound())
            return l;
        u32 ts = g + (u32)8;
        u32 depth = (u32)0;
        u32 te = ts;
        while (te < l.byteLength())
            {
            u8 c = l.byteAt(te);
            if (c == (u8)'[')
                depth = depth + (u32)1;
            else if (c == (u8)']')
                {
                depth = depth - (u32)1;
                if (depth == (u32)0)
                    break;
                }
            te = te + (u32)1;
            }
        if (te >= l.byteLength())
            return l;
        String* ty = l.substringBytes(ts, te + (u32)1 - ts);
        String* alk = String.withCString(", align ");
        u32 al = String.notFound();
        for (u32 f = l.byteIndexOf(alk, te); f != String.notFound(); f = l.byteIndexOf(alk, f + (u32)1))
            al = f;
        if (al == String.notFound() || al <= te + (u32)1)
            return l;
        String* init = l.substringBytes(te + (u32)1, al - te - (u32)1).trimmed();
        u32 ae = al + (u32)8;
        while (ae < l.byteLength() && l.byteAt(ae) >= (u8)'0' && l.byteAt(ae) <= (u8)'9')
            ae = ae + (u32)1;
        u32 padded = (bytes + (u32)16383) & ~(u32)16383;
        String* out = l.substringBytes((u32)0, g);
        if (padded == bytes)
            {
            out.appendFormat(" global %s %s, align 16384", ty.cString(), init.cString());
            }
        else
            {
            u32 pad = padded - bytes;
            out.appendFormat(" global <{ %s, [%u x i8] }> ", ty.cString(), pad);
            if (init.equals(String.withCString("zeroinitializer")))
                out.appendCString("zeroinitializer");
            else
                out.appendFormat("<{ %s %s, [%u x i8] zeroinitializer }>", ty.cString(), init.cString(), pad);
            out.appendCString(", align 16384");
            }
        out.append(l.substringFromByte(ae));
        return out;
        }

    // A line with each global renamed here written as renamed.
    String* renamed(String* l)
        {
        String* out = new String();
        u32 p = (u32)0;
        while (p < l.byteLength())
            {
            u8 c = l.byteAt(p);
            if (c != (u8)'@')
                {
                out.appendByte(c);
                p = p + (u32)1;
                continue;
                }
            u32 e = p + (u32)1;
            // A quoted name runs to its closing quote: the Microsoft C
            // library's string literals are `@"??_C@_0O@...@"`, and an `@`
            // inside one is not the start of another name.
            if (e < l.byteLength() && l.byteAt(e) == (u8)'"')
                {
                e = e + (u32)1;
                while (e < l.byteLength() && l.byteAt(e) != (u8)'"')
                    e = e + (u32)1;
                if (e < l.byteLength())
                    e = e + (u32)1;
                }
            else
                while (e < l.byteLength() && isWordByte(l.byteAt(e)))
                    e = e + (u32)1;
            String* n = l.substringBytes(p, e - p);
            String* sym = (String*)_globals.get((Hashable*)n);
            // A name kept to this file that the reader never met (a static
            // function only clang's half defines): its suffix all the same.
            if (sym == (String*)0 && _localNames != (Map*)0 && _localNames.get((Hashable*)n) != (Object*)0)
                sym = self.symFor(n);
            if (sym != (String*)0 && !n.substringFromByte((u32)1).equals(sym))
                {
                out.appendCString("@");
                out.append(sym);
                }
            else
                out.append(n);
            p = e;
            }
        return out;
        }

    // A definition's `internal` / `private` linkage dropped.
    static String* external(String* l)
        {
        return LlvmReader.dropWord(LlvmReader.dropWord(l, " internal "), " private ");
        }

    static String* dropWord(String* l, u8* word)
        {
        String* r = l;
            {
            String* d = String.withCString(word);
            u32 at = (u32)$FFFFFFFF;
            // Only outside quotes: a c"..." constant, a !"..." string or a
            // quoted @"..." name may hold the word, and taking it out of a
            // constant broke its length ("reserved for internal use" in
            // SQLite, #1091). LLVM writes a quote inside one as \22, so
            // every quote opens or closes one.
            bool quoted = false;
            for (u32 q = (u32)0; q + d.byteLength() <= r.byteLength() && at == (u32)$FFFFFFFF; q = q + (u32)1)
                {
                if (r.byteAt(q) == (u8)'"')
                    quoted = !quoted;
                if (quoted)
                    continue;
                bool same = true;
                for (u32 j = (u32)0; j < d.byteLength() && same; j = j + (u32)1)
                    same = r.byteAt(q + j) == d.byteAt(j);
                if (same)
                    at = q;
                }
            if (at != (u32)$FFFFFFFF)
                {
                String* nr = r.substringBytes((u32)0, at);
                nr.appendCString(" ");
                nr.append(r.substringFromByte(at + d.byteLength()));
                r = nr;
                }
            }
        return r;
        }

    // ── the cursor over one line ────────────────────────────────────────

    void at(String* s)
        {
        _s = s;
        _p = (u32)0;
        }
    bool more(void)
        {
        ws();
        return _p < _s.byteLength();
        }
    void ws(void)
        {
        while (_p < _s.byteLength() && (_s.byteAt(_p) == (u8)' ' || _s.byteAt(_p) == (u8)9))
            _p = _p + (u32)1;
        }
    u8 peek(void)
        {
        ws();
        return _p < _s.byteLength() ? _s.byteAt(_p) : (u8)0;
        }
    bool eat(u8* tok)
        {
        ws();
        String* t = String.withCString(tok);
        if (_p + t.byteLength() > _s.byteLength())
            return false;
        for (u32 k = (u32)0; k < t.byteLength(); k = k + (u32)1)
            if (_s.byteAt(_p + k) != t.byteAt(k))
                return false;
        // A word must end at a word's end.
        u32 e = _p + t.byteLength();
        u8 last = t.byteAt(t.byteLength() - (u32)1);
        if (isWordByte(last) && e < _s.byteLength() && isWordByte(_s.byteAt(e)))
            return false;
        _p = e;
        return true;
        }
    static bool isWordByte(u8 c)
        {
        return (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9')
            || c == (u8)'_' || c == (u8)'.' || c == (u8)'$' || c == (u8)'-';
        }
    // A word: letters, digits, `_ . $ -`, or a `%`/`@` name.
    String* word(void)
        {
        ws();
        u32 b = _p;
        if (_p < _s.byteLength() && (_s.byteAt(_p) == (u8)'%' || _s.byteAt(_p) == (u8)'@'))
            _p = _p + (u32)1;
        if (_p < _s.byteLength() && _s.byteAt(_p) == (u8)'"')
            {
            // A quoted name: `@"odd name"`.
            _p = _p + (u32)1;
            while (_p < _s.byteLength() && _s.byteAt(_p) != (u8)'"')
                _p = _p + (u32)1;
            _p = _p + (u32)1;
            return _s.substringBytes(b, _p - b);
            }
        while (_p < _s.byteLength() && isWordByte(_s.byteAt(_p)))
            _p = _p + (u32)1;
        return _s.substringBytes(b, _p - b);
        }
    // The attributes LLVM writes beside a value or a function: skipped.
    void skipAttrs(void)
        {
        _sawZext = false;
        _sawSret = false;
        _sawByval = false;
        _byvalTy = (String*)0;
        _sawAlign = (u32)0;
        bool again = true;
        while (again)
            {
            again = false;
            ws();
            u32 save = _p;
            String* w = word();
            if (w.equals(String.withCString("noundef")) || w.equals(String.withCString("nonnull"))
                || w.equals(String.withCString("nocapture")) || w.equals(String.withCString("readonly"))
                || w.equals(String.withCString("writeonly")) || w.equals(String.withCString("signext"))
                || w.equals(String.withCString("zeroext")) || w.equals(String.withCString("noalias"))
                || w.equals(String.withCString("inreg")) || w.equals(String.withCString("returned"))
                || w.equals(String.withCString("nofree")) || w.equals(String.withCString("immarg"))
                || w.equals(String.withCString("readnone")) || w.equals(String.withCString("writable"))
                || w.equals(String.withCString("dead_on_unwind")) || w.equals(String.withCString("nonnull")))
                {
                if (w.equals(String.withCString("zeroext")))
                    _sawZext = true;
                again = true;
                }
            else if (w.equals(String.withCString("byval")))
                {
                // `byval(%T)`: a struct the caller copies onto the stack.
                _sawByval = true;
                ws();
                u32 b0 = _p;
                if (peek() == (u8)'(')
                    skipParens();
                if (_p > b0 + (u32)2)
                    _byvalTy = _s.substringBytes(b0 + (u32)1, _p - b0 - (u32)2).trimmed();
                again = true;
                }
            else if (w.equals(String.withCString("sret")))
                {
                // `sret(%T)`: the pointer a large result is written through.
                _sawSret = true;
                ws();
                if (peek() == (u8)'(')
                    skipParens();
                again = true;
                }
            else if (w.equals(String.withCString("align")) || w.equals(String.withCString("dereferenceable"))
                     || w.equals(String.withCString("dereferenceable_or_null")) || w.equals(String.withCString("captures"))
                     || w.equals(String.withCString("initializes")) || w.equals(String.withCString("nofpclass"))
                     || w.equals(String.withCString("range")))
                {
                // `align 8` takes a word, `dereferenceable(24)` its
                // parentheses: a word after those was the parameter's name
                // (every C++ reference parameter has one), and the function
                // read its arguments into the wrong values.
                ws();
                if (peek() == (u8)'(')
                    skipParens();
                else
                    {
                    String* aw = word();
                    if (w.equals(String.withCString("align")))
                        _sawAlign = (u32)LlvmReader.decimal(aw);
                    }
                again = true;
                }
            else
                _p = save;
            }
        }
    void skipParens(void)
        {
        if (peek() != (u8)'(')
            return;
        u32 depth = (u32)0;
        while (_p < _s.byteLength())
            {
            u8 c = _s.byteAt(_p);
            _p = _p + (u32)1;
            if (c == (u8)'(')
                depth = depth + (u32)1;
            else if (c == (u8)')')
                {
                depth = depth - (u32)1;
                if (depth == (u32)0)
                    return;
                }
            }
        }

    // ── types ────────────────────────────────────────────────────────────

    // An LLVM type at the cursor, as LLVM spells it (`i32`, `[8 x i8]`), or 0.
    String* llType(void)
        {
        ws();
        if (peek() == (u8)'[')
            {
            u32 b = _p;
            u32 depth = (u32)0;
            while (_p < _s.byteLength())
                {
                u8 c = _s.byteAt(_p);
                _p = _p + (u32)1;
                if (c == (u8)'[')
                    depth = depth + (u32)1;
                else if (c == (u8)']')
                    {
                    depth = depth - (u32)1;
                    if (depth == (u32)0)
                        break;
                    }
                }
            return _s.substringBytes(b, _p - b);
            }
        if (peek() == (u8)'%')
            {
            u32 save = _p;
            String* sn = word();
            if (_structs.get((Hashable*)sn) != (Object*)0)
                return sn;
            _p = save;
            return (String*)0;
            }
        if (peek() == (u8)'{' || peek() == (u8)'<')
            return (String*)0;
        String* w = word();
        if (w.byteLength() == (u32)0)
            return (String*)0;
        return w;
        }

    // At `{`: a literal struct's text (`{ ptr, i8 }`), else 0 and nothing read.
    String* litStruct(void)
        {
        ws();
        if (peek() != (u8)'{')
            return (String*)0;
        u32 b = _p;
        u32 depth = (u32)0;
        while (_p < _s.byteLength())
            {
            u8 c = _s.byteAt(_p);
            _p = _p + (u32)1;
            if (c == (u8)'{') depth = depth + (u32)1;
            else if (c == (u8)'}') { depth = depth - (u32)1; if (depth == (u32)0) break; }
            }
        return _s.substringBytes(b, _p - b);
        }

    // A result of two integer words, 16 bytes at most: `[2 x i64]` (arm64's
    // std::pair<iterator, bool>), `{ ptr, i8 }` or `{ i64, i64 }` (x86-64's).
    // Both C ABIs return it in two registers (x0:x1, rax:rdx), as an xc
    // aggregate of its size: read as one, "Agg(<id>)", its two words the
    // parts of the value (as an aggregate parameter's). Otherwise 0.
    String* pairTy(String* t)
        {
        if (t == (String*)0 || !_pairRegs)
            return (String*)0;
        String* got = (String*)_pairTys.get((Hashable*)t);
        if (got != (String*)0)
            return got;
        Array* el = LlvmReader.intArrayElems(t);
        if (el != (Array*)0 && el.count() != (u32)2)
            return (String*)0;
        if (el == (Array*)0)
            {
            if (!t.hasPrefix(String.withCString("{ ")) || !t.hasSuffix(String.withCString(" }")))
                return (String*)0;
            String* body = t.substringBytes((u32)2, t.byteLength() - (u32)4);
            u32 c = body.byteIndexOf(String.withCString(", "));
            if (c == String.notFound())
                return (String*)0;
            el = new Array();
            el.add((Object*)body.substringBytes((u32)0, c));
            el.add((Object*)body.substringFromByte(c + (u32)2));
            }
        IRLayout* L = IRLayout.with((u32)0, (u32)1);
        u32 off = (u32)0;
        u32 maxA = (u32)1;
        for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
            {
            String* lt = (String*)el.get(k);
            String* it = irOf(lt);
            if (it == (String*)0 || !(lt.equals(String.withCString("ptr")) || lt.equals(String.withCString("i64"))
                || lt.equals(String.withCString("i32")) || lt.equals(String.withCString("i16")) || lt.equals(String.withCString("i8"))))
                return (String*)0;
            u32 a = alignOf(it);
            if (a > maxA)
                maxA = a;
            off = (off + a - (u32)1) / a * a;
            L.addField(off, it);
            off = off + widthOf(it);
            }
        off = (off + maxA - (u32)1) / maxA * maxA;
        if (off > (u32)16)
            return (String*)0;
        L.setSize(off);
        String* at = String.withFormat("Agg(%u)", _m.addLayout(L));
        _pairTys.set((Hashable*)t, (Object*)at);
        return at;
        }

    // The struct type of a `byval(T)` read by skipAttrs, as the reader takes
    // it for x86-64 System V's stack copy: a struct read already or a literal
    // one, aligned at most 16 (the copy goes at an offset of its alignment
    // in the outgoing area; an over-aligned one is clang's). 0 otherwise.
    String* byvalType(void)
        {
        if (!_sawByval || !_sysv || _byvalTy == (String*)0)
            return (String*)0;
        String* t = _byvalTy.hasPrefix(String.withCString("{")) ? literalStructTy(_byvalTy) : irOf(_byvalTy);
        if (t == (String*)0 || !t.hasPrefix(String.withCString("Agg(")))
            return (String*)0;
        u32 a = alignOf(t);
        if (_sawAlign > a)
            a = _sawAlign;
        if (a > (u32)16)
            return (String*)0;
        return t;
        }

    // The byval mark of a struct of type t passed as argument i.
    String* byvalMark(String* t, u32 i)
        {
        u32 a = alignOf(t);
        if (_sawAlign > a)
            a = _sawAlign;
        return String.withFormat(a > (u32)8 ? "byval16_%u" : "byval_%u", i);
        }

    // A literal struct's type (`{ T, T, ... }`, its fields scalars, arrays,
    // structs read already or literal structs of their own) as
    // "Agg(<layout id>)", naturally aligned; 0 for any field not read.
    String* literalStructTy(String* t)
        {
        if (!t.hasPrefix(String.withCString("{")) || !t.hasSuffix(String.withCString("}")))
            return (String*)0;
        String* had = (String*)_litTys.get((Hashable*)t);
        if (had != (String*)0)
            return had;
        String* body = t.substringBytes((u32)1, t.byteLength() - (u32)2).trimmed();
        Array* fields = new Array();
        u32 depth = (u32)0;
        u32 b = (u32)0;
        for (u32 k = (u32)0; k <= body.byteLength(); k = k + (u32)1)
            {
            u8 c = k < body.byteLength() ? body.byteAt(k) : (u8)',';
            if (c == (u8)'{' || c == (u8)'[' || c == (u8)'<' || c == (u8)'(')
                depth = depth + (u32)1;
            else if (c == (u8)'}' || c == (u8)']' || c == (u8)'>' || c == (u8)')')
                depth = depth - (u32)1;
            else if (c == (u8)',' && depth == (u32)0)
                {
                fields.add((Object*)body.substringBytes(b, k - b).trimmed());
                b = k + (u32)1;
                }
            }
        IRLayout* L = IRLayout.with((u32)0, (u32)1);
        u32 off = (u32)0;
        u32 maxA = (u32)1;
        for (u32 k = (u32)0; k < fields.count(); k = k + (u32)1)
            {
            String* f = (String*)fields.get(k);
            String* it = (String*)0;
            if (f.hasPrefix(String.withCString("{")))
                it = literalStructTy(f);
            else
                {
                String* ae = arrayOf(f);
                if (ae != (String*)0)
                    it = String.withFormat("Agg(%u)", _m.addLayout(IRLayout.array(ae, _arrN, widthOf(ae), alignOf(ae))));
                else
                    it = irOf(f);
                }
            if (it == (String*)0 || it.equals(String.withCString("Void")))
                return (String*)0;
            u32 a = alignOf(it);
            if (a > maxA)
                maxA = a;
            off = (off + a - (u32)1) / a * a;
            L.addField(off, it);
            off = off + widthOf(it);
            }
        off = (off + maxA - (u32)1) / maxA * maxA;
        L.setSize(off);
        String* made = String.withFormat("Agg(%u)", _m.addLayout(L));
        _litTys.set((Hashable*)t, (Object*)made);
        return made;
        }

    // ── small vectors, one value a lane ─────────────────────────────────
    //
    // `<N x T>` (2 <= N <= 16, T an integer, float, double or ptr) inside a
    // function: clang's SROA keeps a struct of two floats as `<2 x float>`
    // (x86-64's C ABI for one), its vectorisers write `<4 x float>`. Read as
    // N values, the value's parts (as an aggregate's): a load or store is
    // one a lane, extractelement and insertelement at a constant index pick
    // or replace a lane, a phi is one a lane, an elementwise arithmetic
    // instruction one a lane, and a shufflevector with a constant mask picks
    // lanes. A vector a call passes or returns (one register in the ABI) is
    // not read, nor a compare, select or cast of one: such a function is
    // clang's, as before.

    // At `<N x T>`: true (nothing read).
    bool vecAt(void)
        {
        ws();
        return _p + (u32)1 < _s.byteLength() && _s.byteAt(_p) == (u8)'<'
            && _s.byteAt(_p + (u32)1) >= (u8)'0' && _s.byteAt(_p + (u32)1) <= (u8)'9';
        }

    // `<N x T>` read: the lanes' IR types (N of them), or 0 for a vector of
    // anything else (nothing is then promised about the position).
    Array* vecType(void)
        {
        ws();
        u32 b = _p;
        while (_p < _s.byteLength() && _s.byteAt(_p) != (u8)'>')
            _p = _p + (u32)1;
        _p = _p + (u32)1;
        String* t = _s.substringBytes(b, _p - b);
        if (!t.hasPrefix(String.withCString("<")) || !t.hasSuffix(String.withCString(">")))
            return (Array*)0;
        String* body = t.substringBytes((u32)1, t.byteLength() - (u32)2);
        u32 x = body.byteIndexOf(String.withCString(" x "));
        if (x == String.notFound())
            return (Array*)0;
        i64 n = LlvmReader.decimal(body.substringBytes((u32)0, x));
        String* el = body.substringFromByte(x + (u32)3);
        if (n < (i64)2 || n > (i64)16)
            return (Array*)0;
        bool ok = el.equals(String.withCString("i8")) || el.equals(String.withCString("i16")) || el.equals(String.withCString("i32"))
            || el.equals(String.withCString("i64")) || el.equals(String.withCString("float")) || el.equals(String.withCString("double"))
            || el.equals(String.withCString("ptr"));
        String* it = ok ? irOf(el) : (String*)0;
        if (it == (String*)0)
            return (Array*)0;
        Array* out = new Array();
        for (i64 k = (i64)0; k < n; k = k + (i64)1)
            out.add((Object*)it);
        return out;
        }

    // A vector operand of lanes `el`: a name whose lanes are known, a
    // constant (`<float 1.0, float 2.0>` or `splat (float 1.0)`), or
    // zeroinitializer / poison / undef (zeros). 0, failed, otherwise.
    Array* vecOperand(Array* el)
        {
        ws();
        Array* parts = (Array*)0;
        if (peek() == (u8)'<')
            {
            eat("<");
            parts = new Array();
            while (more() && peek() != (u8)'>')
                {
                IRValue* ev = typedOperand();
                if (ev == (IRValue*)0)
                    return (Array*)0;
                parts.add((Object*)ev);
                eat(",");
                }
            eat(">");
            }
        else
            {
            String* n = word();
            if (n.equals(String.withCString("zeroinitializer")) || n.equals(String.withCString("poison")) || n.equals(String.withCString("undef")))
                {
                parts = new Array();
                for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                    {
                    String* et = (String*)el.get(k);
                    parts.add((Object*)(et.hasPrefix(String.withCString("F"))
                        ? emit(String.withCString("Const"), et, IROperand.immF(String.withCString("0000000000000000"), et), (IROperand*)0, (IROperand*)0)
                        : et.hasPrefix(String.withCString("Ptr("))
                            ? emit(String.withCString("IntToPtr"), et, IROperand.useVal(emit(String.withCString("Const"), String.withCString("I64"),
                                   IROperand.immI((i64)0, String.withCString("I64")), (IROperand*)0, (IROperand*)0)), (IROperand*)0, (IROperand*)0)
                            : emit(String.withCString("Const"), et, IROperand.immI((i64)0, et), (IROperand*)0, (IROperand*)0)));
                    }
                }
            else if (n.equals(String.withCString("splat")))
                {
                // `splat (i32 2)`: every lane the same constant (newer
                // clangs print a uniform vector constant this way).
                ws();
                eat("(");
                IRValue* sv = typedOperand();
                ws();
                eat(")");
                if (sv != (IRValue*)0)
                    {
                    parts = new Array();
                    for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                        parts.add((Object*)sv);
                    }
                }
            else
                parts = (Array*)_aggParams.get((Hashable*)n);
            }
        if (parts == (Array*)0 || parts.count() != el.count())
            {
            fail("a vector operand not read");
            return (Array*)0;
            }
        for (u32 k = (u32)0; k < parts.count(); k = k + (u32)1)
            if (parts.get(k) == (Object*)0)
                {
                fail("a vector operand not read (a lane not made)");
                return (Array*)0;
                }
        return parts;
        }

    // A constant lane index (`i64 1`, `i32 0`): the number, or -1.
    i64 laneIndex(void)
        {
        llType();
        ws();
        u32 b = _p;
        while (_p < _s.byteLength() && _s.byteAt(_p) >= (u8)'0' && _s.byteAt(_p) <= (u8)'9')
            _p = _p + (u32)1;
        if (_p == b)
            return (i64)-1;
        return LlvmReader.decimal(_s.substringBytes(b, _p - b));
        }

    // res as the value v (an extracted lane): v itself, or a copy of it
    // when a phi has named res already.
    void defineAs(String* res, IRValue* v)
        {
        if (res == (String*)0)
            return;
        if (_vals.get((Hashable*)res) != (Object*)0)
            {
            define(res, String.withCString("Bitcast"), v.ty(), IROperand.useVal(v), (IROperand*)0, (IROperand*)0, (String*)0);
            return;
            }
        _vals.set((Hashable*)res, (Object*)v);
        }

    // Lane k's address of a vector at addr whose lanes are of type et.
    IRValue* laneAddr(IRValue* addr, String* et, u32 k)
        {
        IRValue* b = asPtrTo(addr, et);
        if (k == (u32)0)
            return b;
        IRValue* ix = emit(String.withCString("Const"), String.withCString("I64"), IROperand.immI((i64)k, String.withCString("I64")), (IROperand*)0, (IROperand*)0);
        return emit(String.withCString("ElementAddr"), ptrTo(et), IROperand.useVal(b), IROperand.useVal(ix), (IROperand*)0);
        }

    // An instruction of a small vector, read a lane at a time: true when it
    // was one (read, or failed); false, with nothing read, otherwise.
    bool readVecInsn(String* res, String* op)
        {
        u32 save = _p;
        if (op.equals(String.withCString("load")))
            {
            if (!vecAt())
                {
                _p = save;
                return false;
                }
            Array* el = vecType();
            eat(",");
            IRValue* addr = el != (Array*)0 ? typedOperand() : (IRValue*)0;
            if (el == (Array*)0 || addr == (IRValue*)0)
                {
                fail("a vector load not read");
                return true;
                }
            Array* parts = new Array();
            for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                {
                String* et = (String*)el.get(k);
                IRInsn* ld = IRInsn.with(String.withCString("Load"));
                IRValue* r = new IRValue(et);
                IRValue* mo = new IRValue(String.withCString("Mem"));
                ld.setRes(r);
                ld.setMemRes(mo);
                ld.add(IROperand.useVal(laneAddr(addr, et, k)));
                ld.add(IROperand.useVal(_mem));
                _blk.add(ld);
                _mem = mo;
                parts.add((Object*)r);
                }
            aggDefined(res, parts);
            return true;
            }
        if (op.equals(String.withCString("store")))
            {
            if (!vecAt())
                {
                _p = save;
                return false;
                }
            Array* el = vecType();
            Array* parts = el != (Array*)0 ? vecOperand(el) : (Array*)0;
            if (parts == (Array*)0)
                {
                fail("a vector store not read");
                return true;
                }
            eat(",");
            IRValue* addr = typedOperand();
            if (addr == (IRValue*)0)
                return true;
            for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                {
                IRInsn* st = IRInsn.with(String.withCString("Store"));
                IRValue* mo = new IRValue(String.withCString("Mem"));
                st.add(IROperand.useVal(laneAddr(addr, (String*)el.get(k), k)));
                st.add(IROperand.useVal((IRValue*)parts.get(k)));
                st.add(IROperand.useVal(_mem));
                st.setMemRes(mo);
                _blk.add(st);
                _mem = mo;
                }
            return true;
            }
        if (op.equals(String.withCString("extractelement")))
            {
            Array* el = vecAt() ? vecType() : (Array*)0;
            Array* parts = el != (Array*)0 ? vecOperand(el) : (Array*)0;
            if (parts == (Array*)0)
                {
                fail("an extractelement not read");
                return true;
                }
            eat(",");
            i64 k = laneIndex();
            if (k < (i64)0 || k >= (i64)parts.count())
                {
                fail("an extractelement not read (a lane not constant)");
                return true;
                }
            defineAs(res, (IRValue*)parts.get((u32)k));
            return true;
            }
        if (op.equals(String.withCString("insertelement")))
            {
            Array* el = vecAt() ? vecType() : (Array*)0;
            Array* was = el != (Array*)0 ? vecOperand(el) : (Array*)0;
            if (was == (Array*)0)
                {
                fail("an insertelement not read");
                return true;
                }
            eat(",");
            IRValue* v = typedOperand();
            eat(",");
            i64 k = laneIndex();
            if (v == (IRValue*)0 || k < (i64)0 || k >= (i64)was.count())
                {
                fail("an insertelement not read (a lane not constant)");
                return true;
                }
            Array* parts = new Array();
            parts.addAll(was);
            parts.set((u32)k, (Object*)v);
            aggDefined(res, parts);
            return true;
            }
        if (op.equals(String.withCString("shufflevector")))
            {
            Array* el = vecAt() ? vecType() : (Array*)0;
            Array* a = el != (Array*)0 ? vecOperand(el) : (Array*)0;
            eat(",");
            Array* el2 = a != (Array*)0 && vecAt() ? vecType() : (Array*)0;
            Array* b = el2 != (Array*)0 ? vecOperand(el2) : (Array*)0;
            eat(",");
            Array* mt = b != (Array*)0 && vecAt() ? vecType() : (Array*)0;
            if (mt == (Array*)0)
                {
                fail("a shufflevector not read");
                return true;
                }
            Array* both = new Array();
            both.addAll(a);
            both.addAll(b);
            Array* parts = new Array();
            ws();
            if (eat("zeroinitializer"))
                {
                for (u32 k = (u32)0; k < mt.count(); k = k + (u32)1)
                    parts.add(both.get((u32)0));
                }
            else if (eat("<"))
                {
                while (more() && peek() != (u8)'>')
                    {
                    llType();
                    ws();
                    String* w = word();
                    eat(",");
                    if (w.equals(String.withCString("poison")) || w.equals(String.withCString("undef")))
                        {
                        parts.add(both.get((u32)0));
                        continue;
                        }
                    i64 k = LlvmReader.decimal(w);
                    if (k < (i64)0 || k >= (i64)both.count())
                        {
                        fail("a shufflevector not read (a lane past both)");
                        return true;
                        }
                    parts.add(both.get((u32)k));
                    }
                eat(">");
                }
            if (parts.count() != mt.count())
                {
                fail("a shufflevector not read (its mask)");
                return true;
                }
            aggDefined(res, parts);
            return true;
            }
        if (op.equals(String.withCString("phi")))
            {
            eatFastMath();
            if (!vecAt())
                {
                _p = save;
                return false;
                }
            Array* el = vecType();
            if (el == (Array*)0 || res == (String*)0)
                {
                fail("a vector phi not read");
                return true;
                }
            Array* phis = new Array();
            Array* rs = new Array();
            for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                {
                IRInsn* ph = IRInsn.with(String.withCString("Phi"));
                IRValue* r = new IRValue((String*)el.get(k));
                ph.setRes(r);
                phis.add((Object*)ph);
                rs.add((Object*)r);
                }
            while (eat("["))
                {
                ws();
                u32 vs = _p;
                bool named = peek() == (u8)'%';
                String* vn = (String*)0;
                if (named)
                    vn = word();
                else
                    {
                    // A constant, ending at the comma before its block.
                    i32 depth = (i32)0;
                    while (_p < _s.byteLength() && (depth > (i32)0 || _s.byteAt(_p) != (u8)','))
                        {
                        u8 c = _s.byteAt(_p);
                        if (c == (u8)'(' || c == (u8)'[' || c == (u8)'{' || c == (u8)'<')
                            depth = depth + (i32)1;
                        else if (c == (u8)')' || c == (u8)']' || c == (u8)'}' || c == (u8)'>')
                            depth = depth - (i32)1;
                        _p = _p + (u32)1;
                        }
                    }
                u32 ve = _p;
                eat(",");
                String* bn = word().substringFromByte((u32)1);
                eat("]");
                eat(",");
                IRBlock* pb = blockNamed(bn);
                Array* have = named ? (Array*)_aggParams.get((Hashable*)vn) : (Array*)0;
                if (!named)
                    {
                    // Made in the predecessor, where it flows from.
                    u32 resume = _p;
                    String* line = _s;
                    IRBlock* here = _blk;
                    _blk = pb;
                    at(line.substringBytes(vs, ve - vs));
                    have = vecOperand(el);
                    at(line);
                    _p = resume;
                    _blk = here;
                    if (have == (Array*)0)
                        return true;
                    }
                for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                    {
                    IRInsn* ph = (IRInsn*)phis.get(k);
                    ph.add(IROperand.block(pb));
                    if (have != (Array*)0 && have.count() == el.count() && have.get(k) != (Object*)0)
                        {
                        ph.add(IROperand.useVal((IRValue*)have.get(k)));
                        continue;
                        }
                    // Made later (a loop's next value): filled in once the
                    // function is read (fixPairPhis).
                    ph.add(IROperand.useVal(new IRValue((String*)el.get(k))));
                    _pairFixups.add((Object*)ph);
                    _pairFixups.add((Object*)Number.with(ph.ops().count() - (u32)1));
                    _pairFixups.add((Object*)vn);
                    _pairFixups.add((Object*)Number.with(k));
                    }
                }
            for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                _blk.addPhi((IRInsn*)phis.get(k));
            aggDefined(res, rs);
            return true;
            }
        // `call <N x T> @llvm.fmuladd.vNfK(a, b, c)`: a multiply and an add a
        // lane, the add marked `contract` where C fuses (as the scalar one).
        if ((op.equals(String.withCString("call")) || op.equals(String.withCString("tail"))) && res != (String*)0)
            {
            if (op.equals(String.withCString("tail")))
                eat("call");
            eatFastMath();
            skipAttrs();
            if (!vecAt())
                {
                _p = save;
                return false;
                }
            Array* el = vecType();
            ws();
            String* callee = word();
            if (el == (Array*)0 || !callee.hasPrefix(String.withCString("@llvm.fmuladd.v")) || !eat("("))
                {
                fail("a call of a vector not read");
                return true;
                }
            Array* ops = new Array();
            for (u32 q = (u32)0; q < (u32)3; q = q + (u32)1)
                {
                if (!vecAt())
                    {
                    fail("a call of a vector not read");
                    return true;
                    }
                vecType();
                skipAttrs();
                Array* o = vecOperand(el);
                if (o == (Array*)0)
                    return true;
                ops.add((Object*)o);
                eat(",");
                }
            String* fpred = _fuseMulAdd ? String.withCString("contract") : (String*)0;
            Array* parts = new Array();
            for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                {
                String* et = (String*)el.get(k);
                IRValue* m = emit(String.withCString("FMul"), et, IROperand.useVal((IRValue*)((Array*)ops.get((u32)0)).get(k)),
                                  IROperand.useVal((IRValue*)((Array*)ops.get((u32)1)).get(k)), (IROperand*)0);
                IRInsn* ad = IRInsn.with(String.withCString("FAdd"));
                IRValue* r = new IRValue(et);
                ad.setRes(r);
                if (fpred != (String*)0)
                    ad.setPred(fpred);
                ad.add(IROperand.useVal(m));
                ad.add(IROperand.useVal((IRValue*)((Array*)ops.get((u32)2)).get(k)));
                _blk.add(ad);
                parts.add((Object*)r);
                }
            aggDefined(res, parts);
            return true;
            }
        // Elementwise arithmetic: `fadd fast <4 x float> %a, %b`, `fneg`.
        String* bop = LlvmReader.binOp(op);
        bool neg = op.equals(String.withCString("fneg"));
        if (bop != (String*)0 || neg)
            {
            eatFastMath();
            while (eat("nuw") || eat("nsw") || eat("exact") || eat("disjoint"))
                {
                }
            if (!vecAt())
                {
                _p = save;
                return false;
                }
            Array* el = vecType();
            Array* a = el != (Array*)0 ? vecOperand(el) : (Array*)0;
            Array* b = (Array*)0;
            if (a != (Array*)0 && !neg)
                {
                eat(",");
                b = vecOperand(el);
                }
            if (a == (Array*)0 || (!neg && b == (Array*)0))
                {
                fail("a vector arithmetic instruction not read");
                return true;
                }
            Array* parts = new Array();
            for (u32 k = (u32)0; k < el.count(); k = k + (u32)1)
                {
                String* et = (String*)el.get(k);
                parts.add((Object*)(neg
                    ? emit(String.withCString("FNeg"), et, IROperand.useVal((IRValue*)a.get(k)), (IROperand*)0, (IROperand*)0)
                    : emit(bop, et, IROperand.useVal((IRValue*)a.get(k)), IROperand.useVal((IRValue*)b.get(k)), (IROperand*)0)));
                }
            aggDefined(res, parts);
            return true;
            }
        _p = save;
        return false;
        }

    // At `[`: a constant array's elements (`[i64 ptrtoint (ptr @d to i64),
    // i64 poison]`), each made as an operand; 0 (failed) when one is not read.
    Array* constArrayParts(void)
        {
        eat("[");
        Array* parts = new Array();
        while (more() && peek() != (u8)']')
            {
            IRValue* ev = typedOperand();
            if (ev == (IRValue*)0)
                return (Array*)0;
            parts.add((Object*)ev);
            eat(",");
            }
        if (!eat("]"))
            {
            fail("a constant array not read");
            return (Array*)0;
            }
        return parts;
        }

    // The parts' IR types of a pair type pairTy made.
    Array* pairParts(String* aggT)
        {
        IRLayout* L = layoutOf(aggT);
        Array* out = new Array();
        out.add((Object*)L.typeAt((u32)0));
        out.add((Object*)L.typeAt((u32)1));
        return out;
        }

    // The IR type of an LLVM type (a scalar, ptr, or a struct read already),
    // or 0.
    String* irOf(String* t)
        {
        if (t == (String*)0)
            return (String*)0;
        if (t.hasPrefix(String.withCString("%")))
            return (String*)_structs.get((Hashable*)t);
        if (t.equals(String.withCString("i1"))) return String.withCString("Bool");
        if (t.equals(String.withCString("i8"))) return String.withCString("I8");
        if (t.equals(String.withCString("i16"))) return String.withCString("I16");
        if (t.equals(String.withCString("i32"))) return String.withCString("I32");
        if (t.equals(String.withCString("i64"))) return String.withCString("I64");
        if (t.equals(String.withCString("float"))) return String.withCString("F32");
        if (t.equals(String.withCString("double"))) return String.withCString("F64");
        if (LlvmReader.isHalfTy(t)) return String.withCString("U16");
        if (t.equals(String.withCString("ptr"))) return String.withCString("Ptr(U8, unbanked)");
        if (t.equals(String.withCString("void"))) return String.withCString("Void");
        return (String*)0;
        }
    // An integer type of an odd width (i2 to i63 other than i8, i16 and
    // i32): its bit count, else 0. clang's passes make them (a coroutine's
    // state index is an i2). Such a value is held in the next standard width
    // (narrowIr) with its upper bits clear, so a load masks, a store stores
    // the masked value, and an equality or unsigned compare of two of them
    // is the wide compare. Anything that would need the value to wrap or be
    // signed at its width (arithmetic, a signed compare, a sign extension)
    // still finds no IR type (irOf), and the function stays clang's.
    static i64 narrowBits(String* t)
        {
        if (t == (String*)0 || t.byteLength() < (u32)2 || t.byteLength() > (u32)3 || t.byteAt((u32)0) != (u8)'i')
            return (i64)0;
        i64 n = (i64)0;
        for (u32 k = (u32)1; k < t.byteLength(); k = k + (u32)1)
            {
            u8 c = t.byteAt(k);
            if (c < (u8)'0' || c > (u8)'9')
                return (i64)0;
            n = n * (i64)10 + (i64)(c - (u8)'0');
            }
        if (n < (i64)2 || n > (i64)63 || n == (i64)8 || n == (i64)16 || n == (i64)32)
            return (i64)0;
        return n;
        }
    static String* narrowIr(String* t)
        {
        i64 n = narrowBits(t);
        if (n == (i64)0)
            return (String*)0;
        if (n < (i64)8) return String.withCString("I8");
        if (n < (i64)16) return String.withCString("I16");
        if (n < (i64)32) return String.withCString("I32");
        return String.withCString("I64");
        }
    // The destination type of the cast on this line, read ahead (the word
    // after its last " to "), or 0.
    String* castDest(void)
        {
        u32 at = String.notFound();
        u32 k = _p;
        while (k + (u32)4 <= _s.byteLength())
            {
            if (_s.byteAt(k) == (u8)' ' && _s.byteAt(k + (u32)1) == (u8)'t' && _s.byteAt(k + (u32)2) == (u8)'o'
                && _s.byteAt(k + (u32)3) == (u8)' ')
                at = k + (u32)4;
            k = k + (u32)1;
            }
        if (at == String.notFound())
            return (String*)0;
        u32 e = at;
        while (e < _s.byteLength() && _s.byteAt(e) != (u8)',' && _s.byteAt(e) != (u8)' ')
            e = e + (u32)1;
        return _s.substringBytes(at, e - at);
        }

    // A cast with an odd-width integer on either side (narrowBits), its
    // source type slt read already (snb its width, or 0).
    void readNarrowCast(String* res, String* cast, String* slt, i64 snb)
        {
        String* sir = snb != (i64)0 ? narrowIr(slt) : irOf(slt);
        if (sir == (String*)0)
            {
            fail("a cast not read");
            return;
            }
        skipAttrs();
        IRValue* a = operand(sir);
        if (a == (IRValue*)0 || !eat("to"))
            {
            fail("a cast not read");
            return;
            }
        String* dlt = llType();
        i64 dnb = irOf(dlt) == (String*)0 ? narrowBits(dlt) : (i64)0;
        String* dir = dnb != (i64)0 ? narrowIr(dlt) : irOf(dlt);
        if (dir == (String*)0)
            {
            fail("a cast not read");
            return;
            }
        if (cast.equals(String.withCString("Trunc")) && dnb != (i64)0)
            {
            IRValue* v = a;
            if (widthOf(sir) > widthOf(dir))
                v = emit(String.withCString("Trunc"), dir, IROperand.useVal(a), (IROperand*)0, (IROperand*)0);
            define(res, String.withCString("And"), dir, IROperand.useVal(v),
                   IROperand.immI(((i64)1 << dnb) - (i64)1, dir), (IROperand*)0, (String*)0);
            return;
            }
        if (cast.equals(String.withCString("ZExt")) && snb != (i64)0 && dnb == (i64)0)
            {
            IRValue* v = a;
            if (widthOf(dir) > widthOf(sir))
                v = emit(String.withCString("ZExt"), dir, IROperand.useVal(a), (IROperand*)0, (IROperand*)0);
            define(res, String.withCString("And"), dir, IROperand.useVal(v),
                   IROperand.immI(((i64)1 << snb) - (i64)1, dir), (IROperand*)0, (String*)0);
            return;
            }
        fail("a cast not read");
        }

    static bool isPow2(i64 n) { return n > (i64)0 && (n & (n - (i64)1)) == (i64)0; }

    // An odd-width integer's store size, LLVM's: (n + 7) / 8 bytes, which
    // for i17-i24 and i33-i56 is not a size one load or store has. Such a
    // value goes in pieces of 4, 2 and 1 bytes, the low bytes at the lowest
    // address (the highest on a big-endian target), so nothing past its
    // last byte is read or written.
    static String* pieceIr(u32 p)
        {
        if (p == (u32)4) return String.withCString("I32");
        if (p == (u32)2) return String.withCString("I16");
        return String.withCString("I8");
        }
    static u32 pieceAt(u32 left)
        {
        if (left >= (u32)4) return (u32)4;
        if (left >= (u32)2) return (u32)2;
        return (u32)1;
        }
    // The address of piece [j, j + p) of a size-byte value at addr.
    IRValue* pieceAddr(IRValue* addr, u32 size, u32 j, u32 p)
        {
        u32 off = _bigEndian ? size - j - p : j;
        IRValue* b = asPtrTo(addr, String.withCString("I8"));
        if (off != (u32)0)
            {
            IRValue* ix = emit(String.withCString("Const"), String.withCString("I64"),
                               IROperand.immI((i64)off, String.withCString("I64")), (IROperand*)0, (IROperand*)0);
            b = emit(String.withCString("ElementAddr"), ptrTo(String.withCString("I8")), IROperand.useVal(b),
                     IROperand.useVal(ix), (IROperand*)0);
            }
        return asPtrTo(b, pieceIr(p));
        }
    void storePieces(IRValue* addr, IRValue* v, String* wide, u32 size, bool vol)
        {
        u32 j = (u32)0;
        while (j < size)
            {
            u32 p = LlvmReader.pieceAt(size - j);
            String* pt = LlvmReader.pieceIr(p);
            IRValue* x = v;
            if (j != (u32)0)
                x = emit(String.withCString("LShr"), wide, IROperand.useVal(v),
                         IROperand.immI((i64)(j * (u32)8), wide), (IROperand*)0);
            x = emit(String.withCString("Trunc"), pt, IROperand.useVal(x), (IROperand*)0, (IROperand*)0);
            IRInsn* st = IRInsn.with(String.withCString(vol ? "StoreVolatile" : "Store"));
            IRValue* mo = new IRValue(String.withCString("Mem"));
            st.add(IROperand.useVal(pieceAddr(addr, size, j, p)));
            st.add(IROperand.useVal(x));
            st.add(IROperand.useVal(_mem));
            st.setMemRes(mo);
            _blk.add(st);
            _mem = mo;
            j = j + p;
            }
        }
    IRValue* loadPieces(IRValue* addr, String* wide, u32 size, bool vol)
        {
        IRValue* acc = (IRValue*)0;
        u32 j = (u32)0;
        while (j < size)
            {
            u32 p = LlvmReader.pieceAt(size - j);
            String* pt = LlvmReader.pieceIr(p);
            IRInsn* ld = IRInsn.with(String.withCString(vol ? "LoadVolatile" : "Load"));
            IRValue* r = new IRValue(pt);
            r.setTy(pt);
            IRValue* mo = new IRValue(String.withCString("Mem"));
            ld.setRes(r);
            ld.setMemRes(mo);
            ld.add(IROperand.useVal(pieceAddr(addr, size, j, p)));
            ld.add(IROperand.useVal(_mem));
            _blk.add(ld);
            _mem = mo;
            // I8 and I16 are signed: the piece is masked to its own bytes
            // after it is widened, so its sign never reaches the next.
            IRValue* x = emit(String.withCString("ZExt"), wide, IROperand.useVal(r), (IROperand*)0, (IROperand*)0);
            x = narrowMask(x, wide, (i64)(p * (u32)8));
            if (j != (u32)0)
                x = emit(String.withCString("Shl"), wide, IROperand.useVal(x),
                         IROperand.immI((i64)(j * (u32)8), wide), (IROperand*)0);
            acc = acc == (IRValue*)0 ? x
                : emit(String.withCString("Or"), wide, IROperand.useVal(acc), IROperand.useVal(x), (IROperand*)0);
            j = j + p;
            }
        return acc;
        }

    // v with only its low n bits kept.
    IRValue* narrowMask(IRValue* v, String* wide, i64 n)
        {
        return emit(String.withCString("And"), wide, IROperand.useVal(v),
                    IROperand.immI(((i64)1 << n) - (i64)1, wide), (IROperand*)0);
        }

    u32 widthOf(String* irT)
        {
        if (irT.hasPrefix(String.withCString("Agg(")))
            return layoutOf(irT).size();
        if (irT.equals(String.withCString("Bool")) || irT.equals(String.withCString("I8"))) return (u32)1;
        if (irT.equals(String.withCString("I16")) || irT.equals(String.withCString("U16"))) return (u32)2;
        if (irT.equals(String.withCString("I32")) || irT.equals(String.withCString("F32"))) return (u32)4;
        if (irT.hasPrefix(String.withCString("Ptr("))) return _ptrBytes == (u32)0 ? (u32)8 : _ptrBytes;
        return (u32)8;
        }

    // ── half and bfloat ─────────────────────────────────────────────────

    static bool isHalfTy(String* t)
        {
        return t != (String*)0 && (t.equals(String.withCString("half")) || t.equals(String.withCString("bfloat")));
        }
    // The pack's exponent and mantissa widths: e5m10 (half), e8m7 (bfloat).
    static i64 halfExp(String* t)
        {
        return t.equals(String.withCString("bfloat")) ? (i64)8 : (i64)5;
        }
    static i64 halfMant(String* t)
        {
        return t.equals(String.withCString("bfloat")) ? (i64)7 : (i64)10;
        }
    // The module has FloatPack's routines (the driver lowered them in).
    bool haveFloatPack(void)
        {
        if (_m.symNamed(String.withCString("_xt_fpk_unpack")) != (IRSymbol*)0)
            return true;
        fail("a half or bfloat value, without the 16-bit float routines");
        return false;
        }
    // A call of FloatPack's `name` with `args` and the pack's widths
    // appended; its result is `res` (0: unnamed).
    IRValue* fpkCall(string name, Array* args, String* llt, String* ret, String* res)
        {
        IRInsn* c = IRInsn.with(String.withCString("Call"));
        c.setCc(String.withCString("CallConv::Standard"));
        c.add(IROperand.sym(String.withCString(name)));
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            c.add(IROperand.useVal((IRValue*)args.get(i)));
        c.add(IROperand.useVal(emit(String.withCString("Const"), String.withCString("U32"), IROperand.immI(LlvmReader.halfExp(llt), String.withCString("U32")), (IROperand*)0, (IROperand*)0)));
        c.add(IROperand.useVal(emit(String.withCString("Const"), String.withCString("U32"), IROperand.immI(LlvmReader.halfMant(llt), String.withCString("U32")), (IROperand*)0, (IROperand*)0)));
        c.add(IROperand.useVal(_mem));
        IRValue* r = res != (String*)0 ? valNamed(res, ret) : new IRValue(ret);
        r.setTy(ret);
        c.setRes(r);
        IRValue* mo = new IRValue(String.withCString("Mem"));
        c.setMemRes(mo);
        _blk.add(c);
        _mem = mo;
        return r;
        }
    // A pack's value as the f32 that holds it exactly.
    IRValue* halfToF32(IRValue* v, String* llt, String* res)
        {
        Array* a = new Array();
        a.add((Object*)v);
        return fpkCall("_xt_fpk_unpack", a, llt, String.withCString("F32"), res);
        }
    // An f32 or f64 rounded to the pack.
    IRValue* halfFromFloat(IRValue* v, String* llt, String* res)
        {
        Array* a = new Array();
        a.add((Object*)v);
        return fpkCall(v.ty().equals(String.withCString("F64")) ? "_xt_fpk_pack_f64" : "_xt_fpk_pack_f32", a, llt,
                       String.withCString("U16"), res);
        }
    // The pattern as C's carrier: zero-extended into an F32's bits.
    IRValue* halfToCarrier(IRValue* v)
        {
        IRValue* w = emit(String.withCString("ZExt"), String.withCString("U32"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
        return emit(String.withCString("Bitcast"), String.withCString("F32"), IROperand.useVal(w), (IROperand*)0, (IROperand*)0);
        }
    // ... and back: the carrier's low 16 bits, named `res` (0: unnamed).
    IRValue* halfFromCarrier(IRValue* v, String* res)
        {
        IRValue* w = emit(String.withCString("Bitcast"), String.withCString("U32"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
        if (res == (String*)0)
            return emit(String.withCString("Trunc"), String.withCString("U16"), IROperand.useVal(w), (IROperand*)0, (IROperand*)0);
        define(res, String.withCString("Trunc"), String.withCString("U16"), IROperand.useVal(w), (IROperand*)0, (IROperand*)0, (String*)0);
        return valNamed(res, String.withCString("U16"));
        }

    IRLayout* layoutOf(String* aggT)
        {
        u32 id = (u32)0;
        for (u32 k = (u32)4; k < aggT.byteLength() && aggT.byteAt(k) >= (u8)'0' && aggT.byteAt(k) <= (u8)'9'; k = k + (u32)1)
            id = id * (u32)10 + (u32)(aggT.byteAt(k) - (u8)'0');
        return (IRLayout*)_m.layouts().get(id);
        }
    // A type's alignment: a scalar's own width, a struct's widest field's.
    u32 alignOf(String* irT)
        {
        if (!irT.hasPrefix(String.withCString("Agg(")))
            return widthOf(irT);
        IRLayout* L = layoutOf(irT);
        u32 a = (u32)1;
        if (L.isArray())
            return alignOf(L.elemType());
        u32 aid = (u32)0;
        for (u32 k = (u32)4; k < irT.byteLength() && irT.byteAt(k) >= (u8)'0' && irT.byteAt(k) <= (u8)'9'; k = k + (u32)1)
            aid = aid * (u32)10 + (u32)(irT.byteAt(k) - (u8)'0');
        if (_packedIds.get((Hashable*)Number.withU32(aid)) != (Object*)0)
            return (u32)1;
        for (u32 i = (u32)0; i < L.fieldCount(); i = i + (u32)1)
            {
            u32 fa = alignOf(L.typeAt(i));
            if (fa > a)
                a = fa;
            }
        return a;
        }

    // `%struct.X = type { T, T, ... }`: a layout with C's offsets. A packed
    // one, `<{ T, T, ... }>` (`#pragma pack(1)`, `__attribute__((packed))`):
    // each field right after the one before, the whole aligned 1.
    void readStruct(String* l)
        {
        at(l);
        String* name = word();
        if (!eat("=") || !eat("type"))
            return;
        bool packed = eat("<{");
        if (!packed && !eat("{"))
            return;
        IRLayout* L = IRLayout.with((u32)0, (u32)1);
        u32 off = (u32)0;
        u32 maxA = (u32)1;
        while (more() && peek() != (u8)'}')
            {
            String* ft = llType();
            String* it = (String*)0;
            String* ae = arrayOf(ft);
            // A literal struct field (`{ double, double }`, libstdc++'s
            // std::complex; `{ i64, i64 }` in std::function's storage).
            String* lit = ft == (String*)0 ? litStruct() : (String*)0;
            if (lit != (String*)0)
                it = literalStructTy(lit);
            else if (ae != (String*)0)
                {
                u32 n = _arrN;
                u32 id = _m.addLayout(IRLayout.array(ae, n, widthOf(ae), alignOf(ae)));
                it = String.withFormat("Agg(%u)", id);
                }
            else
                it = irOf(ft);
            if (it == (String*)0 || it.equals(String.withCString("Void")))
                return;     // not read: its uses fail where they are
            u32 a = packed ? (u32)1 : alignOf(it);
            if (a > maxA)
                maxA = a;
            off = (off + a - (u32)1) / a * a;
            L.addField(off, it);
            off = off + widthOf(it);
            eat(",");
            }
        off = (off + maxA - (u32)1) / maxA * maxA;
        L.setSize(off);
        u32 id = _m.addLayout(L);
        if (packed)
            _packedIds.set((Hashable*)Number.withU32(id), (Object*)Number.withU32((u32)1));
        _structs.set((Hashable*)name, (Object*)String.withFormat("Agg(%u)", id));
        }

    static String* ptrTo(String* irT)
        {
        return String.withFormat("Ptr(%s, unbanked)", irT.cString());
        }
    // `[N x T]` -> N and T (in _arrN, the return), or 0 when it is not an array of a scalar.
    u32 _arrN;
    // `[A x [B x T]]`: T's IR type, with A, B (outermost first) in dims.
    String* arrayLeaf(String* t, Array* dims)
        {
        String* cur = t;
        while (cur != (String*)0 && cur.hasPrefix(String.withCString("[")))
            {
            u32 x = cur.indexOfByte((u8)'x');
            if (x == (u32)$FFFFFFFF)
                return (String*)0;
            i64 n = (i64)0;
            for (u32 k = (u32)1; k < x; k = k + (u32)1)
                {
                u8 c = cur.byteAt(k);
                if (c >= (u8)'0' && c <= (u8)'9')
                    n = n * (i64)10 + (i64)(c - (u8)'0');
                }
            dims.add((Object*)Number.withI64(n));
            cur = cur.substringBytes(x + (u32)1, cur.byteLength() - x - (u32)2).trimmed();
            }
        if (dims.count() == (u32)0)
            return (String*)0;
        _arrN = (u32)((Number*)dims.get((u32)0)).asI64();
        return irOf(cur);
        }

    String* arrayOf(String* t)
        {
        if (t == (String*)0 || !t.hasPrefix(String.withCString("[")))
            return (String*)0;
        u32 x = t.indexOfByte((u8)'x');
        if (x == (u32)$FFFFFFFF)
            return (String*)0;
        u32 n = (u32)0;
        for (u32 k = (u32)1; k < x; k = k + (u32)1)
            {
            u8 c = t.byteAt(k);
            if (c >= (u8)'0' && c <= (u8)'9')
                n = n * (u32)10 + (u32)(c - (u8)'0');
            }
        _arrN = n;
        String* inner = t.substringBytes(x + (u32)1, t.byteLength() - x - (u32)2).trimmed();
        return irOf(inner);     // a scalar, or a struct read already
        }

    // ── globals and declarations ────────────────────────────────────────

    String* symFor(String* llName)
        {
        String* have = (String*)_globals.get((Hashable*)llName);
        if (have != (String*)0)
            return have;
        String* n = llName.substringFromByte((u32)1);
        // An assembler label (`@"\01_fwrite"`: a macOS header's __DARWIN_ALIAS
        // or asm("...")) is that symbol exactly: on Mach-O its leading
        // underscore is the one every C name has, which the back end adds.
        if (n.hasPrefix(String.withCString("\"\\01")) && n.byteLength() > (u32)5 && n.byteAt(n.byteLength() - (u32)1) == (u8)'"')
            {
            String* lit = n.substringBytes((u32)4, n.byteLength() - (u32)5);
            if (lit.hasPrefix(String.withCString("_")))
                lit = lit.substringFromByte((u32)1);
            if (lit.byteLength() > (u32)0 && lit.indexOfByte((u8)'.') == (u32)$FFFFFFFF && lit.indexOfByte((u8)'"') == (u32)$FFFFFFFF)
                {
                _globals.set((Hashable*)llName, (Object*)lit);
                return lit;
                }
            }
        // LLVM's own (llvm.global_ctors, llvm.used) keep their names: their
        // meaning is the name, and clang's half must still find it.
        if (n.hasPrefix(String.withCString("llvm.")))
            {
            _globals.set((Hashable*)llName, (Object*)n);
            return n;
            }
        if (n.hasPrefix(String.withCString("\"")) || n.indexOfByte((u8)'.') != (u32)$FFFFFFFF)
            {
            _strN = _strN + (u32)1;
            n = String.withFormat("cg_%u", _strN);
            }
        // Internal or private in clang's IR: this file's suffix, so another
        // file's of the same name stays apart in a program of several.
        if (_localNames != (Map*)0 && _localNames.get((Hashable*)llName) != (Object*)0)
            n = n.appending(_modTag);
        // A name the x86 back end renames (a register or an operand word in
        // Intel syntax: C's `ss`, `al`, `byte`) is given its renamed form on
        // both sides of a split, clang's too, so that the two objects meet.
        else if (x86Reserved(n))
            n = String.withFormat("%s$x", n.cString());
        _globals.set((Hashable*)llName, (Object*)n);
        return n;
        }

    // The first c in s at or after `from`, or $FFFFFFFF.
    static u32 byteAfter(String* s, u8 c, u32 from)
        {
        for (u32 k = from; k < s.byteLength(); k = k + (u32)1)
            if (s.byteAt(k) == c)
                return k;
        return (u32)$FFFFFFFF;
        }

    // A decimal number's value (0 for anything else).
    static i64 decimal(String* w)
        {
        i64 v = (i64)0;
        for (u32 i = (u32)0; i < w.byteLength(); i = i + (u32)1)
            {
            u8 c = w.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                return (i64)0;
            v = v * (i64)10 + (i64)(c - (u8)'0');
            }
        return v;
        }

    // `[N x iK]` with 2 <= N <= 4 and K one of 8, 16, 32, 64: the element
    // type N times; otherwise 0.
    static Array* intArrayElems(String* t)
        {
        if (!t.hasPrefix(String.withCString("[")) || !t.hasSuffix(String.withCString("]")))
            return (Array*)0;
        String* body = t.substringBytes((u32)1, t.byteLength() - (u32)2);
        u32 x = body.byteIndexOf(String.withCString(" x "));
        if (x == String.notFound())
            return (Array*)0;
        i64 n = LlvmReader.decimal(body.substringBytes((u32)0, x));
        String* el = body.substringFromByte(x + (u32)3);
        if (n < (i64)2 || n > (i64)4)
            return (Array*)0;
        if (!el.equals(String.withCString("i64")) && !el.equals(String.withCString("i32"))
            && !el.equals(String.withCString("i16")) && !el.equals(String.withCString("i8")))
            return (Array*)0;
        Array* out = new Array();
        for (i64 k = (i64)0; k < n; k = k + (i64)1)
            out.add((Object*)el);
        return out;
        }

    // As X86_64's safeSym: the words it suffixes with `$x`.
    static bool x86Reserved(String* n)
        {
        String* lower = new String();
        for (u32 i = (u32)0; i < n.byteLength(); i = i + (u32)1)
            {
            u8 c = n.byteAt(i);
            lower.appendByte(c >= (u8)'A' && c <= (u8)'Z' ? (u8)(c + (u8)32) : c);
            }
        String* words = String.withCString(" flags eflags rflags ip eip rip cs ds es fs gs ss st byte word dword qword xmmword ptr offset short near far flat eq ne lt le gt ge mod shl shr and or xor not al ah ax eax rax bl bh bx ebx rbx cl ch cx ecx rcx dl dh dx edx rdx si esi rsi sil di edi rdi dil sp esp rsp spl bp ebp rbp bpl ");
        if (words.contains(String.withFormat(" %s ", lower.cString())))
            return true;
        // r0..r15 with d/w/b, xmm0..xmm15.
        String* t = lower;
        if (t.hasPrefix(String.withCString("xmm")))
            t = t.substringFromByte((u32)3);
        else if (t.hasPrefix(String.withCString("r")))
            {
            t = t.substringFromByte((u32)1);
            if (t.byteLength() > (u32)1 && (t.hasSuffix(String.withCString("d")) || t.hasSuffix(String.withCString("w")) || t.hasSuffix(String.withCString("b"))))
                t = t.substringBytes((u32)0, t.byteLength() - (u32)1);
            }
        else
            return false;
        if (t.byteLength() == (u32)0 || t.byteLength() > (u32)2)
            return false;
        u32 v = (u32)0;
        for (u32 i = (u32)0; i < t.byteLength(); i = i + (u32)1)
            {
            u8 c = t.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                return false;
            v = v * (u32)10 + (u32)(c - (u8)'0');
            }
        return v < (u32)16 && !(t.byteLength() == (u32)2 && t.byteAt((u32)0) == (u8)'0');
        }

    bool hasSym(String* n)
        {
        for (u32 i = (u32)0; i < _m.syms().count(); i = i + (u32)1)
            if (((IRSymbol*)_m.syms().get(i)).name().equals(n))
                return true;
        return false;
        }

    void readGlobal(String* l)
        {
        at(l);
        String* name = word();
        if (!eat("="))
            return;
        // linkage and the like, up to `global` / `constant`.
        bool found = false;
        bool writable = false;
        bool external = false;
        for (u32 guard = (u32)0; guard < (u32)8 && !found; guard = guard + (u32)1)
            {
            String* w = word();
            if (w.equals(String.withCString("global")) || w.equals(String.withCString("constant")))
                {
                found = true;
                writable = w.equals(String.withCString("global"));
                }
            if (w.equals(String.withCString("external")) || w.equals(String.withCString("extern_weak")))
                external = true;
            if (w.byteLength() == (u32)0)
                return;
            }
        if (!found)
            return;
        String* t = llType();
        String* sym = symFor(name);
        String* elem = arrayOf(t);
        // An array of arrays (`int a[R][C]`): R * C of its innermost element,
        // which is what its address addresses (GEPs into it index that).
        Array* dims = new Array();
        String* leaf = arrayLeaf(t, dims);
        if (leaf != (String*)0 && dims.count() > (u32)1)
            {
            i64 all = (i64)1;
            for (u32 d = (u32)0; d < dims.count(); d = d + (u32)1)
                all = all * ((Number*)dims.get(d)).asI64();
            elem = leaf;
            _arrN = (u32)all;
            }
        if (elem != (String*)0)
            {
            u32 n = _arrN;
            ws();
            if (_s.substringFromByte(_p).hasPrefix(String.withCString("c\"")))
                {
                // A string: its bytes, `\XX` escapes undone.
                _p = _p + (u32)2;
                Array* bytes = new Array();
                while (_p < _s.byteLength() && _s.byteAt(_p) != (u8)'"')
                    {
                    u8 c = _s.byteAt(_p);
                    if (c == (u8)'\\' && _p + (u32)2 < _s.byteLength())
                        {
                        c = (u8)(hexNibble(_s.byteAt(_p + (u32)1)) * (u8)16 + hexNibble(_s.byteAt(_p + (u32)2)));
                        _p = _p + (u32)3;
                        }
                    else
                        _p = _p + (u32)1;
                    bytes.add((Object*)Number.with((u32)c));
                    }
                if (_split)
                    {
                    // clang's: a reference to its bytes.
                    IRLayout* SL = IRLayout.array(elem, n, widthOf(elem), alignOf(elem));
                    IRSymbol* ss = IRSymbol.dataGlobal(sym, String.withFormat("Agg(%u)", _m.addLayout(SL)));
                    ss.setAttr(String.withCString("extern"), true);
                    _m.addSym(ss);
                    }
                else
                    _m.addSym(IRSymbol.stringLit(sym, bytes));
                _globalElem.set((Hashable*)name, (Object*)elem);
                return;
                }
            IRLayout* L = IRLayout.array(elem, n, widthOf(elem), alignOf(elem));
            u32 id = _m.addLayout(L);
            IRSymbol* gs = IRSymbol.dataGlobal(sym, String.withFormat("Agg(%u)", id));
            if (_split)
                gs.setAttr(String.withCString("extern"), true);
            // A writable numeric array of 64 KB and more that clang's half
            // defines gets pages of its own there (rest() pads it and puts it
            // on a 16 KB boundary), as an xc program's own does in the back
            // end; `gpupage` on this side has the optimiser register it.
            u8 ec = elem.byteLength() > (u32)0 ? elem.byteAt((u32)0) : (u8)0;
            u64 total = (u64)n * (u64)widthOf(elem);
            if (_split && writable && !external && (ec == (u8)'U' || ec == (u8)'I' || ec == (u8)'F')
                && total >= (u64)65536 && total < (u64)$80000000)
                {
                gs.setAttr(String.withCString("gpupage"), true);
                _cpage.set((Hashable*)name, (Object*)Number.withU32((u32)total));
                }
            _m.addSym(gs);
            _globalElem.set((Hashable*)name, (Object*)elem);
            return;
            }
        String* it = irOf(t);
        if (it != (String*)0 && !it.equals(String.withCString("Void")))
            {
            // A scalar. Split, it is clang's, with its initial value; whole,
            // its initial value is not carried yet (zero).
            IRSymbol* gs = IRSymbol.dataGlobal(sym, it);
            if (_split)
                gs.setAttr(String.withCString("extern"), true);
            _m.addSym(gs);
            _globalElem.set((Hashable*)name, (Object*)it);
            }
        }
    static u8 hexNibble(u8 c)
        {
        if (c >= (u8)'0' && c <= (u8)'9') return (u8)(c - (u8)'0');
        if (c >= (u8)'a' && c <= (u8)'f') return (u8)(c - (u8)'a' + (u8)10);
        if (c >= (u8)'A' && c <= (u8)'F') return (u8)(c - (u8)'A' + (u8)10);
        return (u8)0;
        }

    void readDeclare(String* l)
        {
        readSignature(l, true);
        }

    // `define`/`declare RET @name(PARAMS)`: the symbol, with the C ABI.
    // C's unsigned char and short (2026-10-25). The reader's integers are
    // signed (I8, I16, kept sign-extended in a register), but LLVM marks a
    // return of an unsigned narrow type `zeroext`: the CALLER, clang's code
    // included, then reads the whole register and does not extend again, so
    // arm64 returned (unsigned short)65535 as -1. Such a function returns a
    // U8 / U16, zero-extended; a call reads that and narrows it back to the
    // signed I8 / I16 the rest of the reader expects.
    bool eatZeroExt(void)
        {
        ws();
        u32 save = _p;
        String* w = word();
        if (w != (String*)0 && w.equals(String.withCString("zeroext")))
            return true;
        _p = save;
        return false;
        }

    // A signed I8 / I16 as the U8 / U16 of the same bits, zero-extended.
    IRValue* toUnsigned(IRValue* v)
        {
        String* ut = unsignedOf(v.ty());
        if (ut.equals(v.ty()))
            return v;
        IRValue* w = emit(String.withCString("ZExt"), String.withCString("I32"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
        i64 mask = v.ty().equals(String.withCString("I8")) ? (i64)255 : (i64)65535;
        IRValue* m = emit(String.withCString("And"), String.withCString("I32"), IROperand.useVal(w), IROperand.immI(mask, String.withCString("I32")), (IROperand*)0);
        return emit(String.withCString("Trunc"), ut, IROperand.useVal(m), (IROperand*)0, (IROperand*)0);
        }

    // A U8 / U16 back to the signed I8 / I16 the reader works in.
    IRValue* toSigned(IRValue* u, String* t)
        {
        IRValue* w = emit(String.withCString("ZExt"), String.withCString("I32"), IROperand.useVal(u), (IROperand*)0, (IROperand*)0);
        return emit(String.withCString("Trunc"), t, IROperand.useVal(w), (IROperand*)0, (IROperand*)0);
        }

    static String* unsignedOf(String* t)
        {
        if (t == (String*)0)
            return t;
        if (t.equals(String.withCString("I8")))
            return String.withCString("U8");
        if (t.equals(String.withCString("I16")))
            return String.withCString("U16");
        return t;
        }

    void readSignature(String* l, bool decl)
        {
        at(l);
        word(); // define / declare
        String* ret = (String*)0;
        String* name = (String*)0;
        bool zx = false;
        for (u32 guard = (u32)0; guard < (u32)12 && name == (String*)0; guard = guard + (u32)1)
            {
            ws();
            if (peek() == (u8)'@')
                {
                name = word();
                break;
                }
            if (eatZeroExt())
                {
                zx = true;
                continue;
                }
            u32 save = _p;
            String* t = llType();
            if (t == (String*)0)
                t = litStruct();
            if (t != (String*)0 && (irOf(t) != (String*)0 || pairTy(t) != (String*)0))
                ret = t;
            if (_p == save)
                _p = _p + (u32)1;
            }
        if (name == (String*)0 || ret == (String*)0)
            return;
        // llvm.* intrinsics are not symbols.
        if (name.hasPrefix(String.withCString("@llvm.")))
            return;
        String* sym = symFor(name);
        // A two-word result (pairTy): the aggregate it is read as.
        String* irRet = irOf(ret) == (String*)0 ? pairTy(ret) : (zx ? unsignedOf(irOf(ret)) : irOf(ret));
        // A half or bfloat travels as C passes it: in an F32's low half.
        bool retHalf = LlvmReader.isHalfTy(ret);
        if (retHalf)
            irRet = String.withCString("F32");
        _retTy.set((Hashable*)name, (Object*)irRet);
        if (!decl)
            _defined.set((Hashable*)name, (Object*)Number.with((u32)1));
        Array* ptys = new Array();
        Array* halves = new Array();    // the indices of the half / bfloat parameters
        Array* llps = new Array();      // the LLVM parameter types, for a `declare`
        bool variadic = false;
        bool sret0 = false;             // the first parameter is `sret`
        Array* byvalPs = new Array();   // the byval parameters' marks
        if (eat("("))
            {
            while (more() && peek() != (u8)')')
                {
                if (eat("..."))
                    {
                    variadic = true;
                    continue;
                    }
                String* pt = llType();
                if (pt == (String*)0)
                    return;
                skipAttrs();
                if (_sawSret && ptys.count() == (u32)0)
                    sret0 = true;
                // A byval struct (x86-64 System V): the struct type, marked.
                String* bvt = byvalType();
                if (bvt != (String*)0)
                    {
                    byvalPs.add((Object*)byvalMark(bvt, ptys.count()));
                    ptys.add((Object*)bvt);
                    llps.add((Object*)String.withFormat("%s byval(%s) align %u", pt.cString(), _byvalTy.cString(),
                                                        _sawAlign != (u32)0 ? _sawAlign : alignOf(bvt)));
                    if (peek() == (u8)'%')
                        word();
                    eat(",");
                    continue;
                    }
                // A zeroext narrow parameter is the unsigned type (eatZeroExt).
                if (LlvmReader.isHalfTy(pt))
                    {
                    halves.add((Object*)Number.withU32(ptys.count()));
                    ptys.add((Object*)String.withCString("F32"));
                    }
                else
                    ptys.add((Object*)(_sawZext ? unsignedOf(irOf(pt)) : irOf(pt)));
                llps.add((Object*)(_sawZext ? String.withFormat("%s zeroext", pt.cString()) : pt));
                if (peek() == (u8)'%')
                    word();
                eat(",");
                }
            }
        if (!decl)
            {
            String* dl = String.withFormat("declare %s%s %s(", zx ? "zeroext " : "", ret.cString(), name.cString());
            for (u32 i = (u32)0; i < llps.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    dl.appendCString(", ");
                dl.append((String*)llps.get(i));
                }
            if (variadic)
                dl.appendCString(llps.count() > (u32)0 ? ", ..." : "...");
            dl.appendCString(")");
            _declOf.set((Hashable*)name, (Object*)dl);
            }
        // A function xcc defines with a hidden result pointer returns it
        // (readFunction), as its symbol says.
        if (!decl && sret0 && irRet.equals(String.withCString("Void")) && ptys.count() > (u32)0)
            {
            irRet = (String*)ptys.get((u32)0);
            _retTy.set((Hashable*)name, (Object*)irRet);
            }
        String* sig = String.withCString("(");
        for (u32 i = (u32)0; i < ptys.count(); i = i + (u32)1)
            {
            if (i > (u32)0)
                sig.appendCString(", ");
            sig.append((String*)ptys.get(i));
            }
        sig.appendCString(") -> ");
        sig.append(irRet);
        // A function this file defines is compiled by xcc and called only
        // from it (the whole program is read): xc's own convention. A C
        // library function is reached through the C ABI. A symbol the
        // module has already (a C function the xc runtime declares too)
        // stays as it is.
        if (!hasSym(sym))
            {
            IRSymbol* fs = IRSymbol.func(sym, sig, variadic, decl || _cabiAll);
            for (u32 i = (u32)0; i < byvalPs.count(); i = i + (u32)1)
                fs.setAttr((String*)byvalPs.get(i), true);
            for (u32 i = (u32)0; i < halves.count(); i = i + (u32)1)
                fs.setAttr(String.withFormat("half_%u", ((Number*)halves.get(i)).asU32()), true);
            if (retHalf)
                fs.setAttr(String.withCString("half_ret"), true);
            // Split, clang's code calls it: a root for dead-function removal.
            if (_split && !decl)
                fs.setAttr(String.withCString("exported"), true);
            _m.addSym(fs);
            }
        // Defined here under a name the xc runtime declares too (a program's
        // own malloc or free): a root as well, since the runtime and clang's
        // code call it by that name. Inlined into its callers and then
        // removed, it left those calls to the C library's.
        else if (_split && !decl)
            {
            for (u32 i = (u32)0; i < _m.syms().count(); i = i + (u32)1)
                {
                IRSymbol* es = (IRSymbol*)_m.syms().get(i);
                if (es.name().equals(sym))
                    es.setAttr(String.withCString("exported"), true);
                }
            }
        }

    // ── a function ───────────────────────────────────────────────────────

    void fail(u8* what)
        {
        String* w = String.withFormat("%s (in %s: `%s`)", what, _fn != (IRFunc*)0 ? _fn.name().cString() : "?",
                                      _s != (String*)0 ? _s.trimmed().cString() : "");
        if (_why == (String*)0)
            _why = w;
        if (_fnWhy == (String*)0)
            _fnWhy = w;
        _bad = true;
        }
    bool _bad;
    String* _fnWhy;      // why the function being read is not, if it is not
    bool _msvc;          // the IR is clang's for windows-msvc (its volatile rule)
    Array* _unreadWhy;   // String@, beside _unread

    // Why each unread function was not read (as many as unread()).
    Array* unreadWhy(void)
        {
        return _unreadWhy;
        }

    void noteUnread(String* name)
        {
        _unread.add((Object*)name);
        _unreadWhy.add((Object*)(_fnWhy != (String*)0 ? _fnWhy : String.withCString("?")));
        }

    void readFunction(Array* lines, u32 head, u32 end)
        {
        at((String*)lines.get(head));
        word();
        String* ret = (String*)0;
        String* name = (String*)0;
        bool zx = false;
        for (u32 guard = (u32)0; guard < (u32)12 && name == (String*)0; guard = guard + (u32)1)
            {
            ws();
            if (peek() == (u8)'@')
                {
                name = word();
                break;
                }
            if (eatZeroExt())
                {
                zx = true;
                continue;
                }
            u32 save = _p;
            String* t = llType();
            if (t == (String*)0)
                t = litStruct();
            if (t != (String*)0 && (irOf(t) != (String*)0 || pairTy(t) != (String*)0))
                ret = t;
            if (_p == save)
                _p = _p + (u32)1;
            }
        if (name == (String*)0 || ret == (String*)0)
            return;
        _fn = new IRFunc();
        _fn.setName(symFor(name));
        // noinline: an attribute group on the define line (`... #3 {`), or
        // the word itself.
        String* hl = (String*)lines.get(head);
        if (hl.contains(String.withCString(" noinline ")))
            _fn.setNoInline(true);
        else if (_noInlineGroups != (Map*)0)
            {
            u32 q = LlvmReader.byteAfter(hl, (u8)'#', (u32)0);
            while (q != (u32)$FFFFFFFF && !_fn.noInline())
                {
                u32 e = q + (u32)1;
                while (e < hl.byteLength() && hl.byteAt(e) >= (u8)'0' && hl.byteAt(e) <= (u8)'9')
                    e = e + (u32)1;
                if (e > q + (u32)1 && _noInlineGroups.get((Hashable*)hl.substringBytes(q, e - q)) != (Object*)0)
                    _fn.setNoInline(true);
                q = LlvmReader.byteAfter(hl, (u8)'#', e);
                }
            }
        String* pairRet = irOf(ret) == (String*)0 ? pairTy(ret) : (String*)0;
        _retPair = pairRet != (String*)0 ? pairParts(pairRet) : (Array*)0;
        _fn.setRet(pairRet != (String*)0 ? pairRet : (zx ? unsignedOf(irOf(ret)) : irOf(ret)));
        _retHalf = LlvmReader.isHalfTy(ret);
        if (_retHalf)
            _fn.setRet(String.withCString("F32"));
        _halfParams = new Array();
        _vals = new Map();
        _pins = new Map();
        _blocks = new Map();
        _blockNames = new Map();
        _pairFixups = new Array();
        _swEdges = new Array();
        _pinOff = (u32)0;
        _bad = false;
        _fnWhy = (String*)0;
        _zxParams = new Array();
        _byvalParams = new Array();
        _aggParams = new Map();
        _sretParam = (IRValue*)0;
        _pendingInvoke = (IRInsn*)0;
        _invokeAfter = new Array();
        _lastPad = (IRInsn*)0;
        u32 nParams = (u32)0;
        u32 gprs = (u32)0;      // integer-class parameters, an aggregate's elements each
        bool anyAgg = false;
        if (eat("("))
            {
            while (more() && peek() != (u8)')')
                {
                String* pt = llType();
                // `[2 x i64] %s.coerce`: a small struct passed by value (a
                // std::span, a string_view), its words in consecutive
                // integer registers. Read as that many parameters, which is
                // the same registers while every integer-class parameter is
                // in one (counted below; x86-64 has 6).
                Array* elems = pt != (String*)0 ? LlvmReader.intArrayElems(pt) : (Array*)0;
                if (elems != (Array*)0)
                    {
                    skipAttrs();
                    String* an = word();
                    Array* vs = new Array();
                    for (u32 k = (u32)0; k < elems.count(); k = k + (u32)1)
                        {
                        IRValue* ev = new IRValue(irOf((String*)elems.get(k)));
                        _fn.addParam(ev);
                        vs.add((Object*)ev);
                        }
                    _aggParams.set((Hashable*)an, (Object*)vs);
                    gprs = gprs + elems.count();
                    anyAgg = true;
                    nParams = nParams + elems.count();
                    eat(",");
                    continue;
                    }
                // `ptr byval(%T) align A %p` (x86-64 System V): the struct
                // the caller copied onto the stack, an aggregate parameter;
                // %p is a slot of its own holding it (stored at entry).
                if (pt != (String*)0 && irOf(pt) != (String*)0)
                    {
                    u32 bsave = _p;
                    skipAttrs();
                    if (_sawByval)
                        {
                        String* bt = byvalType();
                        String* bn = word();
                        if (bt == (String*)0)
                            {
                            fail("a byval parameter not read");
                            noteUnread(name);
                            if (_split)
                                _bad = false;
                            return;
                            }
                        IRValue* bv = new IRValue(bt);
                        _fn.addParam(bv);
                        u32 pa = alignOf(bt);
                        if (pa < (u32)8)
                            pa = (u32)8;
                        _pinOff = (_pinOff + pa - (u32)1) / pa * pa;
                        IRPinned* bpin = IRPinned.with(new IRValue(bt), bt, _pinOff, false);
                        _pinOff = _pinOff + (widthOf(bt) + (u32)7) / (u32)8 * (u32)8;
                        _fn.addPinned(bpin);
                        _pins.set((Hashable*)bn, (Object*)bpin);
                        _byvalParams.add((Object*)bpin);
                        _byvalParams.add((Object*)bv);
                        gprs = gprs + (u32)0;
                        nParams = nParams + (u32)1;
                        eat(",");
                        continue;
                        }
                    _p = bsave;
                    }
                // An odd-width integer parameter is read only when the caller
                // zero-extends it (`zeroext`): it then arrives masked, as the
                // reader holds such values (narrowBits).
                bool narrowP = pt != (String*)0 && irOf(pt) == (String*)0 && narrowBits(pt) != (i64)0;
                if (pt == (String*)0 || (irOf(pt) == (String*)0 && !narrowP))
                    {
                    fail("a parameter of a type not read");
                    noteUnread(name);
                    if (_split)
                        _bad = false;
                    return;
                    }
                skipAttrs();
                if (narrowP && !_sawZext)
                    {
                    fail("an odd-width parameter not zero-extended");
                    noteUnread(name);
                    if (_split)
                        _bad = false;
                    return;
                    }
                // The hidden result pointer (a C++ std::string returned, a
                // large struct): the first parameter, arriving where the
                // ABI puts it (x8 on arm64), and returned (rax on x86-64,
                // as both its ABIs ask). Anywhere else (the MSVC C++ ABI's
                // `this` first) the function is clang's.
                bool sretHere = _sawSret;
                if (sretHere && nParams != (u32)0)
                    {
                    fail("an sret parameter after the first");
                    noteUnread(name);
                    if (_split)
                        _bad = false;
                    return;
                    }
                String* pn = word();
                String* ut = narrowP ? narrowIr(pt) : _sawZext ? unsignedOf(irOf(pt)) : irOf(pt);
                bool halfP = LlvmReader.isHalfTy(pt);
                if (halfP)
                    ut = String.withCString("F32");
                if (!ut.hasPrefix(String.withCString("F")))
                    gprs = gprs + (u32)1;
                IRValue* v = new IRValue(ut);
                _fn.addParam(v);
                _vals.set((Hashable*)pn, (Object*)v);
                // C's carrier, its pattern taken out before the first instruction.
                if (halfP)
                    {
                    _halfParams.add((Object*)pn);
                    _halfParams.add((Object*)v);
                    }
                if (sretHere)
                    {
                    _sretParam = v;
                    _fn.setSretParam(true);
                    if (_fn.ret().equals(String.withCString("Void")))
                        _fn.setRet(ut);
                    }
                if (!halfP && !narrowP && !ut.equals(irOf(pt)))
                    {
                    // Narrowed to the signed type before the first instruction.
                    _zxParams.add((Object*)pn);
                    _zxParams.add((Object*)v);
                    }
                nParams = nParams + (u32)1;
                eat(",");
                }
            }
        if (anyAgg && gprs > (u32)6)
            {
            fail("a parameter of a type not read (an aggregate past the integer registers)");
            noteUnread(name);
            if (_split)
                _bad = false;
            return;
            }
        _mem = new IRValue(String.withCString("Mem"));
        _fn.addParam(_mem);
        // The entry block: its own label when the IR names its values, else
        // the next number after the parameters.
        _blk = (IRBlock*)0;
        u32 first = head + (u32)1;
        while (first < end && ((String*)lines.get(first)).trimmed().byteLength() == (u32)0)
            first = first + (u32)1;
        if (first >= end || ((String*)lines.get(first)).hasPrefix(String.withCString(" ")))
            {
            _blk = blockNamed(String.withFormat("%u", nParams));
            _fn.addBlock(_blk);
            }
        for (u32 i = head + (u32)1; i < end && !_bad; i = i + (u32)1)
            {
            String* l = (String*)lines.get(i);
            String* t = l.trimmed();
            if (t.byteLength() == (u32)0 || t.hasPrefix(String.withCString(";")))
                continue;
            // A label: `10:` (with a `; preds` comment after it).
            if (!l.hasPrefix(String.withCString(" ")))
                {
                u32 colon = t.indexOfByte((u8)':');
                if (colon != (u32)$FFFFFFFF)
                    {
                    IRBlock* nb = blockNamed(t.substringBytes((u32)0, colon));
                    // A block reached by falling through is not LLVM: each ends in a terminator.
                    _blk = nb;
                    _fn.addBlock(nb);
                    continue;
                    }
                }
            if (_byvalParams.count() > (u32)0)
                {
                // Each byval parameter into its slot, before the first instruction.
                for (u32 k = (u32)0; k + (u32)1 < _byvalParams.count(); k = k + (u32)2)
                    {
                    IRPinned* bpin = (IRPinned*)_byvalParams.get(k);
                    IRValue* ba = emit(String.withCString("AddrOf"), ptrTo(bpin.val().ty()), IROperand.useVal(bpin.val()), (IROperand*)0, (IROperand*)0);
                    IRInsn* bs = IRInsn.with(String.withCString("Store"));
                    IRValue* bmo = new IRValue(String.withCString("Mem"));
                    bs.add(IROperand.useVal(ba));
                    bs.add(IROperand.useVal((IRValue*)_byvalParams.get(k + (u32)1)));
                    bs.add(IROperand.useVal(_mem));
                    bs.setMemRes(bmo);
                    _blk.add(bs);
                    _mem = bmo;
                    }
                _byvalParams = new Array();
                }
            if (_zxParams.count() > (u32)0)
                {
                for (u32 k = (u32)0; k + (u32)1 < _zxParams.count(); k = k + (u32)2)
                    {
                    IRValue* u = (IRValue*)_zxParams.get(k + (u32)1);
                    String* st = u.ty().equals(String.withCString("U8")) ? String.withCString("I8") : String.withCString("I16");
                    _vals.set((Hashable*)_zxParams.get(k), (Object*)toSigned(u, st));
                    }
                _zxParams = new Array();
                }
            if (_halfParams.count() > (u32)0)
                {
                if (!haveFloatPack())
                    break;
                for (u32 k = (u32)0; k + (u32)1 < _halfParams.count(); k = k + (u32)2)
                    _vals.set((Hashable*)_halfParams.get(k), (Object*)halfFromCarrier((IRValue*)_halfParams.get(k + (u32)1), (String*)0));
                _halfParams = new Array();
                }
            // A switch's cases are on the lines up to its `]`: one line.
            if (t.hasSuffix(String.withCString("[")) && t.contains(String.withCString("switch ")))
                {
                String* all = t.copy();
                while (i + (u32)1 < end)
                    {
                    i = i + (u32)1;
                    String* ct = ((String*)lines.get(i)).trimmed();
                    all.appendCString(" ");
                    all.append(ct);
                    if (ct.hasPrefix(String.withCString("]")))
                        break;
                    }
                t = all;
                }
            lineOf(t);
            if (_readHandlers && readHandlerLine(t))
                continue;
            readInsn(t);
            }
        if (!_bad && _swEdges.count() > (u32)0)
            fixSwitchPhis();
        if (_readHandlers && !_bad)
            fixPairPhis();
        if (_readHandlers && !_bad)
            splitPhiPads();
        IRDbg.clearCurrent();
        if (_bad)
            {
            // Split, the function is clang's: noted, and the build goes on.
            noteUnread(name);
            if (_split)
                _bad = false;
            return;
            }
        selectsSinkFirst();
        _fn.setPinnedSize(_pinOff);
        _m.addFunc(_fn);
        _readFns.add((Object*)name);
        }

    // A multiply-add whose fused and unfused results are the same in every
    // case, so that it need not be marked `contract`: one factor is +-1 (the
    // product is exact), or one factor is +-2^k, k >= 1, and the addend is
    // +-0 (the product is exact unless it overflows, and then both give the
    // same infinity). perlin.cpp's `0.0f - 2.0f * v` reaches here as
    // fmuladd(v, -2, 0): unmarked, it is a plain add that a select can
    // compute after its branch (selectsSinkFirst).
    final bool mulAddExact(IRValue* a, IRValue* b, IRValue* c)
        {
        u32 sa = scaleOfConst(a);
        u32 sb = scaleOfConst(b);
        if (sa == (u32)1 || sb == (u32)1)
            return true;
        if (sa == (u32)0 && sb == (u32)0)
            return false;
        String* hc = (String*)_fconstHex.get((Hashable*)c);
        if (hc == (String*)0 || hc.byteLength() != (u32)16)
            return false;
        for (u32 k = (u32)1; k < (u32)16; k = k + (u32)1)
            if (hc.byteAt(k) != (u8)'0')
                return false;
        return hc.byteAt((u32)0) == (u8)'0' || hc.byteAt((u32)0) == (u8)'8';
        }

    // A float constant's scale: 1 for +-1, 2 for +-2^k with k >= 1 (and
    // finite), 0 for anything else or a value that is not a constant.
    final u32 scaleOfConst(IRValue* v)
        {
        String* h = (String*)_fconstHex.get((Hashable*)v);
        if (h == (String*)0 || h.byteLength() != (u32)16)
            return (u32)0;
        u32 e = (u32)0;
        for (u32 k = (u32)0; k < (u32)3; k = k + (u32)1)
            e = e * (u32)16 + (u32)LlvmReader.hexNibble(h.byteAt(k));
        e = e & (u32)$7FF;
        for (u32 k = (u32)3; k < (u32)16; k = k + (u32)1)
            if (h.byteAt(k) != (u8)'0')
                return (u32)0;
        if (e == (u32)$3FF)
            return (u32)1;
        if (e > (u32)$3FF && e < (u32)$7FF)
            return (u32)2;
        return (u32)0;
        }

    // clang's instcombine writes `(g & 1) != 0 ? 0 - u : u` as
    // `select (icmp eq (and g, 1), 0), u, (0 - u)`: the value worth computing
    // only when it is chosen is the false one. A float Select whose false
    // value is a plain add, subtract, multiply or divide read only there, and
    // whose true value is not one, is turned round (the compare negated, the
    // arms swapped) when nothing else reads the compare. The x86-64 back end
    // then computes that value after the Select's branch, as it does for C's
    // own selects: perlin.cpp's grad() computed both arms of 16 selects a
    // pixel. A `contract` operation (a multiply-add that fuses) is left as it
    // is, so it still fuses as clang's does.
    final void selectsSinkFirst(void)
        {
        Map* uses = new Map();
        Map* defs = new Map();
        for (u32 b = (u32)0; b < _fn.blocks().count(); b = b + (u32)1)
            {
            IRBlock* bb = (IRBlock*)_fn.blocks().get(b);
            noteSelUses(bb.phis(), uses, defs);
            noteSelUses(bb.insns(), uses, defs);
            if (bb.term() != 0)
                {
                Array* t = new Array();
                t.add((Object*)bb.term());
                noteSelUses(t, uses, defs);
                }
            }
        for (u32 b = (u32)0; b < _fn.blocks().count(); b = b + (u32)1)
            {
            Array* insns = ((IRBlock*)_fn.blocks().get(b)).insns();
            for (u32 i = (u32)0; i < insns.count(); i = i + (u32)1)
                {
                IRInsn* n = (IRInsn*)insns.get(i);
                if (!n.isOp(opSelect) || n.res() == (IRValue*)0 || n.ops().count() != (u32)3
                    || !IRType.isFloat(n.res().ty()))
                    continue;
                if (negArmAsSub(n, (u32)2, (u32)1, insns, uses, defs) || negArmAsSub(n, (u32)1, (u32)2, insns, uses, defs))
                    i = insns.indexOf((Object*)n);
                IROperand* c = (IROperand*)n.ops().get((u32)0);
                IROperand* t = (IROperand*)n.ops().get((u32)1);
                IROperand* f = (IROperand*)n.ops().get((u32)2);
                if (!sinkableArm(f, uses, defs) || sinkableArm(t, uses, defs))
                    continue;
                if (c.kind() != (u8)OPK_USE || c.val() == (IRValue*)0 || useCountOf(uses, c.val()) != (i64)1)
                    continue;
                IRInsn* cmp = (IRInsn*)defs.get((Hashable*)c.val());
                if (cmp == (IRInsn*)0 || !cmp.isOp(opICmp) || cmp.pred() == (String*)0)
                    continue;
                String* np = notIntPred(cmp.pred());
                if (np == (String*)0)
                    continue;
                cmp.setPred(np);
                n.ops().set((u32)1, (Object*)f);
                n.ops().set((u32)2, (Object*)t);
                }
            }
        }

    // clang folds the negation of `c ? 0 - K*x : K*x` into the constant: the
    // one arm is K*x, the other x*(-K) + 0 (an fmuladd, mulAddExact). With
    // K a power of two of at least one, x*(-K) + 0 is 0 - K*x in every case
    // (the products are exact, and a zero product gives +0 both ways), so
    // that arm is read as `0 - <the other arm>`, just before the select:
    // one multiply, the other arm read twice, and the subtraction an arm
    // the select can compute after its branch, as C's own select does.
    // Both arms and the select in one block; arm `na` is the add, `nm` the
    // multiply.
    final bool negArmAsSub(IRInsn* sel, u32 na, u32 nm, Array* insns, Map* uses, Map* defs)
        {
        IROperand* oa = (IROperand*)sel.ops().get(na);
        IROperand* om = (IROperand*)sel.ops().get(nm);
        if (oa.kind() != (u8)OPK_USE || om.kind() != (u8)OPK_USE || oa.val() == (IRValue*)0 || om.val() == (IRValue*)0
            || useCountOf(uses, oa.val()) != (i64)1)
            return false;
        IRInsn* add = (IRInsn*)defs.get((Hashable*)oa.val());
        IRInsn* mul = (IRInsn*)defs.get((Hashable*)om.val());
        if (add == (IRInsn*)0 || mul == (IRInsn*)0 || !add.isOp(opFAdd) || !mul.isOp(opFMul)
            || add.pred() != (String*)0 || mul.pred() != (String*)0 || add.ops().count() != (u32)2 || mul.ops().count() != (u32)2)
            return false;
        if (insns.indexOf((Object*)add) >= insns.count() || insns.indexOf((Object*)mul) >= insns.count())
            return false;
        IROperand* p = (IROperand*)add.ops().get((u32)0);
        IROperand* z = (IROperand*)add.ops().get((u32)1);
        if (p.kind() != (u8)OPK_USE || p.val() == (IRValue*)0 || z.kind() != (u8)OPK_USE || z.val() == (IRValue*)0
            || useCountOf(uses, p.val()) != (i64)1)
            return false;
        String* zh = (String*)_fconstHex.get((Hashable*)z.val());
        if (zh == (String*)0 || !zh.equals(String.withCString("0000000000000000")))
            return false;
        IRInsn* nm2 = (IRInsn*)defs.get((Hashable*)p.val());
        if (nm2 == (IRInsn*)0 || !nm2.isOp(opFMul) || nm2.pred() != (String*)0 || nm2.ops().count() != (u32)2
            || insns.indexOf((Object*)nm2) >= insns.count())
            return false;
        // The same x, and constants K and -K, K a power of two >= 1.
        IROperand* x1 = (IROperand*)nm2.ops().get((u32)0);
        IROperand* k1 = (IROperand*)nm2.ops().get((u32)1);
        IROperand* x2 = (IROperand*)mul.ops().get((u32)0);
        IROperand* k2 = (IROperand*)mul.ops().get((u32)1);
        if (x1.kind() != (u8)OPK_USE || x2.kind() != (u8)OPK_USE || x1.val() != x2.val()
            || k1.kind() != (u8)OPK_USE || k2.kind() != (u8)OPK_USE)
            return false;
        String* h1 = (String*)_fconstHex.get((Hashable*)k1.val());
        String* h2 = (String*)_fconstHex.get((Hashable*)k2.val());
        if (h1 == (String*)0 || h2 == (String*)0 || scaleOfConst(k2.val()) == (u32)0
            || h2.byteAt((u32)0) >= (u8)'8' || h1.byteLength() != (u32)16 || h2.byteLength() != (u32)16)
            return false;
        if ((u32)LlvmReader.hexNibble(h1.byteAt((u32)0)) != (u32)LlvmReader.hexNibble(h2.byteAt((u32)0)) + (u32)8)
            return false;
        if (!h1.substringFromByte((u32)1).equals(h2.substringFromByte((u32)1)))
            return false;
        IRInsn* sub = IRInsn.with(String.withCString("FSub"));
        sub.setRes(add.res());
        sub.add(IROperand.useVal(z.val()));
        sub.add(IROperand.useVal(om.val()));
        sub.copyDbg(add);
        insns.remove((Object*)add);
        insns.remove((Object*)nm2);
        insns.insert(insns.indexOf((Object*)sel), (Object*)sub);
        defs.set((Hashable*)add.res(), (Object*)sub);
        uses.set((Hashable*)om.val(), (Object*)Number.with(useCountOf(uses, om.val()) + (i64)1));
        return true;
        }

    static void noteSelUses(Array* list, Map* uses, Map* defs)
        {
        for (u32 i = (u32)0; i < list.count(); i = i + (u32)1)
            {
            IRInsn* n = (IRInsn*)list.get(i);
            if (n.res() != (IRValue*)0)
                defs.set((Hashable*)n.res(), (Object*)n);
            for (u32 k = (u32)0; k < n.ops().count(); k = k + (u32)1)
                {
                IROperand* o = (IROperand*)n.ops().get(k);
                if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0)
                    continue;
                uses.set((Hashable*)o.val(), (Object*)Number.with(useCountOf(uses, o.val()) + (i64)1));
                }
            }
        }

    static i64 useCountOf(Map* uses, IRValue* v)
        {
        Number* c = (Number*)uses.get((Hashable*)v);
        return c == (Number*)0 ? (i64)0 : c.asI64();
        }

    // A Select arm the x86-64 back end may compute after the branch: a plain
    // two-operand FAdd, FSub, FMul or FDiv read only by the Select.
    static bool sinkableArm(IROperand* o, Map* uses, Map* defs)
        {
        if (o.kind() != (u8)OPK_USE || o.val() == (IRValue*)0 || useCountOf(uses, o.val()) != (i64)1)
            return false;
        IRInsn* d = (IRInsn*)defs.get((Hashable*)o.val());
        if (d == (IRInsn*)0 || d.ops().count() != (u32)2 || d.pred() != (String*)0)
            return false;
        return d.isOp(opFAdd) || d.isOp(opFSub) || d.isOp(opFMul) || d.isOp(opFDiv);
        }

    static String* notIntPred(String* p)
        {
        if (p.equals(String.withCString("EQ"))) return String.withCString("NE");
        if (p.equals(String.withCString("NE"))) return String.withCString("EQ");
        if (p.equals(String.withCString("ULT"))) return String.withCString("UGE");
        if (p.equals(String.withCString("UGE"))) return String.withCString("ULT");
        if (p.equals(String.withCString("ULE"))) return String.withCString("UGT");
        if (p.equals(String.withCString("UGT"))) return String.withCString("ULE");
        if (p.equals(String.withCString("SLT"))) return String.withCString("SGE");
        if (p.equals(String.withCString("SGE"))) return String.withCString("SLT");
        if (p.equals(String.withCString("SLE"))) return String.withCString("SGT");
        if (p.equals(String.withCString("SGT"))) return String.withCString("SLE");
        return (String*)0;
        }

    // `switch iN %x, label %default [ iN K, label %case ... ]` (after
    // `switch`): a chain of compares, this block the first, each block
    // going to its case's target when x is K, else to the next block, and
    // the last to the default. A case going to the default is dropped.
    // Each edge is noted for fixSwitchPhis.
    void readSwitch(void)
        {
        String* t = irOf(llType());
        if (t == (String*)0)
            {
            fail("a switch on a type not read");
            return;
            }
        IRValue* x = operand(t);
        if (x == (IRValue*)0)
            return;
        eat(",");
        eat("label");
        IRBlock* dflt = blockNamed(word().substringFromByte((u32)1));
        if (!eat("["))
            {
            fail("a switch not read");
            return;
            }
        IRBlock* src = _blk;
        String* label = _blk.name();
        IRBlock* cur = _blk;
        u32 n = (u32)0;
        while (more() && !eat("]"))
            {
            if (llType() == (String*)0)
                {
                fail("a switch case not read");
                return;
                }
            _blk = cur;
            IRValue* k = operand(t);
            if (k == (IRValue*)0)
                return;
            eat(",");
            eat("label");
            IRBlock* tgt = blockNamed(word().substringFromByte((u32)1));
            if (tgt == dflt)
                continue;
            n = n + (u32)1;
            IRBlock* next = blockNamed(String.withFormat("%s.sw%u", label.cString(), n));
            _fn.addBlock(next);
            IRInsn* z = IRInsn.with(String.withCString("ICmp"));
            IRValue* zv = new IRValue(String.withCString("Bool"));
            z.setRes(zv);
            z.setPred(String.withCString("EQ"));
            z.add(IROperand.useVal(x));
            z.add(IROperand.useVal(k));
            cur.add(z);
            IRInsn* b = IRInsn.with(String.withCString("CondBranch"));
            b.add(IROperand.useVal(zv));
            b.add(IROperand.block(tgt));
            b.add(IROperand.block(next));
            cur.setTerm(b);
            _swEdges.add((Object*)src);
            _swEdges.add((Object*)cur);
            _swEdges.add((Object*)tgt);
            cur = next;
            }
        IRInsn* d = IRInsn.with(String.withCString("Branch"));
        d.add(IROperand.block(dflt));
        cur.setTerm(d);
        _swEdges.add((Object*)src);
        _swEdges.add((Object*)cur);
        _swEdges.add((Object*)dflt);
        _blk = src;
        }

    // A phi's entry from a switch's block becomes one entry, of the same
    // value, from each block of its chain that goes to the phi's block.
    void fixSwitchPhis(void)
        {
        Array* done = new Array();
        for (u32 e = (u32)0; e < _swEdges.count(); e = e + (u32)3)
            {
            IRBlock* tgt = (IRBlock*)_swEdges.get(e + (u32)2);
            if (done.contains((Object*)tgt))
                continue;
            done.add((Object*)tgt);
            Array* phis = tgt.phis();
            for (u32 q = (u32)0; q < phis.count(); q = q + (u32)1)
                {
                IRInsn* phi = (IRInsn*)phis.get(q);
                Array* ops = phi.ops();
                Array* out = new Array();
                Array* seen = new Array();
                for (u32 j = (u32)0; j + (u32)1 < ops.count(); j = j + (u32)2)
                    {
                    IROperand* bo = (IROperand*)ops.get(j);
                    IROperand* vo = (IROperand*)ops.get(j + (u32)1);
                    bool fromSwitch = false;
                    for (u32 f = (u32)0; f < _swEdges.count(); f = f + (u32)3)
                        if ((IRBlock*)_swEdges.get(f) == bo.blk() && (IRBlock*)_swEdges.get(f + (u32)2) == tgt)
                            {
                            fromSwitch = true;
                            break;
                            }
                    if (!fromSwitch)
                        {
                        out.add((Object*)bo);
                        out.add((Object*)vo);
                        continue;
                        }
                    if (seen.contains((Object*)bo.blk()))
                        continue;
                    seen.add((Object*)bo.blk());
                    for (u32 f = (u32)0; f < _swEdges.count(); f = f + (u32)3)
                        if ((IRBlock*)_swEdges.get(f) == bo.blk() && (IRBlock*)_swEdges.get(f + (u32)2) == tgt)
                            {
                            out.add((Object*)IROperand.block((IRBlock*)_swEdges.get(f + (u32)1)));
                            out.add((Object*)vo);
                            }
                    }
                ops.removeAll();
                ops.addAll(out);
                }
            }
        }

    IRBlock* blockNamed(String* label)
        {
        IRBlock* b = (IRBlock*)_blocks.get((Hashable*)label);
        if (b == (IRBlock*)0)
            {
            // xc's IR names a block with letters, digits, `_ $ .`: any other
            // byte of clang's label (`lpad6.loopexit.split-lp`) is written
            // `_x` and its hex, and a name met already takes a count.
            String* nm = String.withCString("bb_");
            for (u32 k = (u32)0; k < label.byteLength(); k = k + (u32)1)
                {
                u8 c = label.byteAt(k);
                if ((c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9')
                    || c == (u8)'_' || c == (u8)'$' || c == (u8)'.')
                    nm.appendByte(c);
                else
                    nm.appendFormat("_x%02x", (u32)c);
                }
            String* base = nm;
            u32 n = (u32)0;
            while (_blockNames.get((Hashable*)nm) != (Object*)0)
                {
                n = n + (u32)1;
                nm = String.withFormat("%s_%u", base.cString(), n);
                }
            _blockNames.set((Hashable*)nm, (Object*)nm);
            b = new IRBlock(nm);
            _blocks.set((Hashable*)label, (Object*)b);
            }
        return b;
        }

    // The value `%name` has, made now (with type t) when it is defined later.
    IRValue* valNamed(String* name, String* t)
        {
        IRValue* v = (IRValue*)_vals.get((Hashable*)name);
        if (v == (IRValue*)0)
            {
            v = new IRValue(t);
            _vals.set((Hashable*)name, (Object*)v);
            }
        return v;
        }

    // ── operands ────────────────────────────────────────────────────────

    IRValue* emit(String* op, String* ty, IROperand* a, IROperand* b, IROperand* c)
        {
        IRInsn* n = IRInsn.with(op);
        IRValue* r = new IRValue(ty);
        n.setRes(r);
        if (a != (IROperand*)0) n.add(a);
        if (b != (IROperand*)0) n.add(b);
        if (c != (IROperand*)0) n.add(c);
        _blk.add(n);
        return r;
        }

    // A compare `op` (ICmp, FCmp) of a and b by pred, its result a new value.
    IRValue* emitPred(String* op, String* ty, IRValue* a, IRValue* b, String* pred)
        {
        IRInsn* n = IRInsn.with(op);
        IRValue* r = new IRValue(ty);
        n.setRes(r);
        n.add(IROperand.useVal(a));
        n.add(IROperand.useVal(b));
        n.setPred(pred);
        _blk.add(n);
        return r;
        }

    // v's value when the current block made it a non-negative integer
    // literal (operand's Const), else -1.
    i64 constImm(IRValue* v)
        {
        Array* ins = _blk.insns();
        u32 i = ins.count();
        while (i > (u32)0)
            {
            i = i - (u32)1;
            IRInsn* n = (IRInsn*)ins.get(i);
            if (n.res() != v)
                continue;
            if (!n.isOp(opConst) || n.ops().count() != (u32)1)
                return (i64)-1;
            IROperand* o = (IROperand*)n.ops().get((u32)0);
            return o.kind() == (u8)OPK_IMMI && o.imm() >= (i64)0 ? o.imm() : (i64)-1;
            }
        return (i64)-1;
        }

    // An operand of IR type t at the cursor: a value, a global's address, or a
    // constant (made a Const). 0, with the function failed, when not read.
    IRValue* operand(String* t)
        {
        ws();
        u8 c = peek();
        if (c == (u8)'%')
            {
            String* n = word();
            IRPinned* pin = (IRPinned*)_pins.get((Hashable*)n);
            if (pin != (IRPinned*)0)
                return emit(String.withCString("AddrOf"), ptrTo(pin.val().ty()), IROperand.useVal(pin.val()), (IROperand*)0, (IROperand*)0);
            return valNamed(n, t);
            }
        if (c == (u8)'@')
            {
            String* n = word();
            String* sym = (String*)_globals.get((Hashable*)n);
            if (sym == (String*)0)
                {
                fail("a global not read");
                return (IRValue*)0;
                }
            String* e = (String*)_globalElem.get((Hashable*)n);
            String* pt = e != (String*)0 ? ptrTo(e) : String.withCString("Ptr(U8, unbanked)");
            return emit(String.withCString("AddrOf"), pt, IROperand.sym(sym), (IROperand*)0, (IROperand*)0);
            }
        // A constant expression `getelementptr inbounds (T, ptr @g, i64 0, i64 K)`:
        // the element's address, made here.
        ws();
        if (_s.substringFromByte(_p).hasPrefix(String.withCString("getelementptr")))
            {
            word();
            eat("inbounds");
            eat("nuw");
            eat("nusw");
            // `inrange(-24, 8)` (a vtable's address point, LLVM 19's
            // spelling): a promise about the range, nothing to compute.
            ws();
            if (_s.substringFromByte(_p).hasPrefix(String.withCString("inrange(")))
                {
                while (_p < _s.byteLength() && _s.byteAt(_p) != (u8)')')
                    _p = _p + (u32)1;
                _p = _p + (u32)1;
                }
            if (!eat("("))
                {
                fail("a constant expression not read");
                return (IRValue*)0;
                }
            IRValue* g = gepValue();
            eat(")");
            return g;
            }
        // `ptrtoint (ptr @g to i64)` (a pointer difference against a global)
        // and `inttoptr (i64 K to ptr)`: the conversion, made here.
        bool p2i = _s.substringFromByte(_p).hasPrefix(String.withCString("ptrtoint ("));
        if (p2i || _s.substringFromByte(_p).hasPrefix(String.withCString("inttoptr (")))
            {
            word();
            eat("(");
            IRValue* a = typedOperand();
            if (a == (IRValue*)0)
                return (IRValue*)0;
            eat("to");
            String* tt = irOf(llType());
            if (tt == (String*)0 || !eat(")"))
                {
                fail("a constant expression not read");
                return (IRValue*)0;
                }
            return emit(String.withCString(p2i ? "PtrToInt" : "IntToPtr"), tt, IROperand.useVal(a), (IROperand*)0, (IROperand*)0);
            }
        u32 cb = _p;
        while (_p < _s.byteLength() && _s.byteAt(_p) != (u8)',' && _s.byteAt(_p) != (u8)')'
               && _s.byteAt(_p) != (u8)' ' && _s.byteAt(_p) != (u8)']' && _s.byteAt(_p) != (u8)'>')
            _p = _p + (u32)1;
        String* w = _s.substringBytes(cb, _p - cb);
        // A constant of a type the reader does not hold (an odd-width integer
        // in arithmetic, an integer wider than 64 bits): the instruction is
        // not read, and the function stays clang's, as for any other value of
        // such a type. Used as a type, it crashed the compile (#1672).
        if (t == (String*)0)
            {
            fail("a constant of a type not held");
            return (IRValue*)0;
            }
        if (w.equals(String.withCString("true")) || w.equals(String.withCString("false")))
            return emit(String.withCString("Const"), t, IROperand.immI(w.equals(String.withCString("true")) ? (i64)1 : (i64)0, t), (IROperand*)0, (IROperand*)0);
        if (w.equals(String.withCString("null")))
            {
            IRValue* z = emit(String.withCString("Const"), String.withCString("I64"), IROperand.immI((i64)0, String.withCString("I64")), (IROperand*)0, (IROperand*)0);
            return emit(String.withCString("IntToPtr"), t, IROperand.useVal(z), (IROperand*)0, (IROperand*)0);
            }
        if (w.equals(String.withCString("undef")) || w.equals(String.withCString("poison")) || w.equals(String.withCString("zeroinitializer")))
            {
            if (t.hasPrefix(String.withCString("F")))
                return emit(String.withCString("Const"), t, IROperand.immF(String.withCString("0000000000000000"), t), (IROperand*)0, (IROperand*)0);
            return emit(String.withCString("Const"), t, IROperand.immI((i64)0, t), (IROperand*)0, (IROperand*)0);
            }
        // A half (`0xH3C00`) or bfloat (`0xR3F80`) constant: its pattern;
        // LLVM 23 spells it `f0x3C00`.
        if (((w.hasPrefix(String.withCString("0xH")) || w.hasPrefix(String.withCString("0xR"))) && w.byteLength() == (u32)7)
            || (w.hasPrefix(String.withCString("f0x")) && w.byteLength() == (u32)7))
            {
            i64 bits = (i64)0;
            for (u32 k = (u32)3; k < (u32)7; k = k + (u32)1)
                bits = bits * (i64)16 + (i64)LlvmReader.hexNibble(w.byteAt(k));
            return emit(String.withCString("Const"), String.withCString("U16"), IROperand.immI(bits, String.withCString("U16")), (IROperand*)0, (IROperand*)0);
            }
        if (t.hasPrefix(String.withCString("F")))
            {
            String* hex = (String*)0;
            if (w.hasPrefix(String.withCString("0x")))
                hex = w.substringFromByte((u32)2);
            // LLVM 23 spells a float by its OWN bits, `f0x3AC00000` (clang
            // 23.1 on Windows; older clangs wrote the double's `0x3F58...`).
            // Read as 0 before, which made every C program's float constant
            // that is not a short decimal zero.
            else if (w.hasPrefix(String.withCString("f0x")) && w.byteLength() == (u32)11)
                hex = LlvmReader.f32BitsAsF64Hex(w.substringFromByte((u32)3));
            // And a double by its bits too, `f0x43DFFFFFFFFFFFFF` (LLVM 23;
            // older clangs wrote `0x43DF...`): it went to the decimal
            // reader and came out another number (SQLite's float formatting
            // printed 24.75 as 0.0e+399, #1092).
            else if (w.hasPrefix(String.withCString("f0x")) && w.byteLength() == (u32)19)
                hex = w.substringFromByte((u32)3);
            else
                {
                // The encoder's hex is in memory order (little-endian):
                // the IR's is the number's, most significant byte first.
                String* le = FloatEncoding.hexForLiteral(w, true);
                hex = new String();
                for (u32 k = le.byteLength(); k >= (u32)2; k = k - (u32)2)
                    hex.append(le.substringBytes(k - (u32)2, (u32)2));
                }
            // Lower-case digits, as the xc front end and the code generators
            // print a float constant (LLVM writes `0x3FE0...`).
            String* lh = hex.lowercased();
            IRValue* fv = emit(String.withCString("Const"), t, IROperand.immF(lh, t), (IROperand*)0, (IROperand*)0);
            _fconstHex.set((Hashable*)fv, (Object*)lh);
            return fv;
            }
        if (w.byteLength() > (u32)0 && (w.byteAt((u32)0) == (u8)'-' || (w.byteAt((u32)0) >= (u8)'0' && w.byteAt((u32)0) <= (u8)'9')))
            {
            i64 v = (i64)0;
            bool neg = w.byteAt((u32)0) == (u8)'-';
            for (u32 k = neg ? (u32)1 : (u32)0; k < w.byteLength(); k = k + (u32)1)
                v = v * (i64)10 + (i64)(w.byteAt(k) - (u8)'0');
            if (neg)
                v = (i64)0 - v;
            return emit(String.withCString("Const"), t, IROperand.immI(v, t), (IROperand*)0, (IROperand*)0);
            }
        fail("an operand not read");
        return (IRValue*)0;
        }

    // `TYPE operand` (with its attributes), as a value of that type.
    IRValue* typedOperand(void)
        {
        String* t = irOf(llType());
        if (t == (String*)0)
            {
            fail("an operand of a type not read");
            return (IRValue*)0;
            }
        skipAttrs();
        return operand(t);
        }

    // ── atomics ─────────────────────────────────────────────────────────
    //
    // An atomic of an integer of 8 to 64 bits or a pointer: an AtomicRMW,
    // CmpXchg, AtomicLoad, AtomicStore or Fence on the memory token, the
    // ordering an immediate (ATOMIC_*). Others (floating-point RMWs, i128,
    // nand/min/max) are clang's.

    // `syncscope("singlethread")` (a signal fence's): true. Any other scope
    // is the whole system's, as no syncscope is.
    bool atomicScope(void)
        {
        ws();
        if (!_s.substringFromByte(_p).hasPrefix(String.withCString("syncscope(")))
            return false;
        bool single = _s.substringFromByte(_p).hasPrefix(String.withCString("syncscope(\"singlethread\")"));
        while (_p < _s.byteLength() && _s.byteAt(_p) != (u8)')')
            _p = _p + (u32)1;
        _p = _p + (u32)1;
        return single;
        }

    // The ordering at the cursor (after any syncscope), or $FF with the
    // function failed.
    u32 atomicOrder(void)
        {
        atomicScope();
        if (eat("monotonic")) return (u32)ATOMIC_RELAXED;
        if (eat("acquire")) return (u32)ATOMIC_ACQUIRE;
        if (eat("release")) return (u32)ATOMIC_RELEASE;
        if (eat("acq_rel")) return (u32)ATOMIC_ACQREL;
        if (eat("seq_cst")) return (u32)ATOMIC_SEQCST;
        fail("an atomic ordering not read");
        return (u32)$FF;
        }

    // Whether an atomic can be of IR type t: an integer of 8 to 64 bits or a
    // pointer.
    bool atomicType(String* t)
        {
        if (t == (String*)0)
            return false;
        if (t.hasPrefix(String.withCString("Ptr(")))
            return true;
        return t.equals(String.withCString("I8")) || t.equals(String.withCString("I16"))
            || t.equals(String.withCString("I32")) || t.equals(String.withCString("I64"));
        }

    // n on the memory token, its result r (0 for none).
    void atomicInsn(IRInsn* n, IRValue* r)
        {
        IRValue* mo = new IRValue(String.withCString("Mem"));
        if (r != (IRValue*)0)
            n.setRes(r);
        n.setMemRes(mo);
        n.add(IROperand.useVal(_mem));
        _blk.add(n);
        _mem = mo;
        }

    // `load atomic [volatile] T, ptr P [syncscope] ORDER, align N`.
    void readAtomicLoad(String* res)
        {
        eat("volatile");
        String* t = irOf(llType());
        eat(",");
        IRValue* addr = typedOperand();
        if (!atomicType(t) || addr == (IRValue*)0)
            {
            fail("an atomic load of this type");
            return;
            }
        u32 o = atomicOrder();
        if (o == (u32)$FF)
            return;
        IRInsn* n = IRInsn.with(String.withCString("AtomicLoad"));
        n.add(IROperand.useVal(asPtrTo(addr, t)));
        n.add(IROperand.immI((i64)o, String.withCString("I32")));
        IRValue* r = valNamed(res, t);
        r.setTy(t);
        atomicInsn(n, r);
        }

    // `store atomic [volatile] T V, ptr P [syncscope] ORDER, align N`.
    void readAtomicStore(void)
        {
        eat("volatile");
        IRValue* v = typedOperand();
        eat(",");
        IRValue* addr = typedOperand();
        if (v == (IRValue*)0 || addr == (IRValue*)0 || !atomicType(v.ty()))
            {
            fail("an atomic store of this type");
            return;
            }
        u32 o = atomicOrder();
        if (o == (u32)$FF)
            return;
        IRInsn* n = IRInsn.with(String.withCString("AtomicStore"));
        n.add(IROperand.useVal(asPtrTo(addr, v.ty())));
        n.add(IROperand.useVal(v));
        n.add(IROperand.immI((i64)o, String.withCString("I32")));
        atomicInsn(n, (IRValue*)0);
        }

    // `atomicrmw [volatile] OP ptr P, T V [syncscope] ORDER, align N`.
    void readAtomicRmw(String* res)
        {
        eat("volatile");
        i64 k = (i64)-1;
        if (eat("xchg")) k = (i64)ATOMIC_RMW_XCHG;
        else if (eat("add")) k = (i64)ATOMIC_RMW_ADD;
        else if (eat("sub")) k = (i64)ATOMIC_RMW_SUB;
        else if (eat("and")) k = (i64)ATOMIC_RMW_AND;
        else if (eat("or")) k = (i64)ATOMIC_RMW_OR;
        else if (eat("xor")) k = (i64)ATOMIC_RMW_XOR;
        if (k < (i64)0)
            {
            fail("an atomicrmw of this operation");
            return;
            }
        IRValue* addr = typedOperand();
        eat(",");
        IRValue* v = typedOperand();
        if (addr == (IRValue*)0 || v == (IRValue*)0 || !atomicType(v.ty())
            || (k != (i64)ATOMIC_RMW_XCHG && v.ty().hasPrefix(String.withCString("Ptr("))))
            {
            fail("an atomicrmw of this type");
            return;
            }
        u32 o = atomicOrder();
        if (o == (u32)$FF)
            return;
        IRInsn* n = IRInsn.with(String.withCString("AtomicRMW"));
        n.add(IROperand.useVal(asPtrTo(addr, v.ty())));
        n.add(IROperand.useVal(v));
        n.add(IROperand.immI(k, String.withCString("I32")));
        n.add(IROperand.immI((i64)o, String.withCString("I32")));
        IRValue* r = valNamed(res, v.ty());
        r.setTy(v.ty());
        atomicInsn(n, r);
        }

    // `cmpxchg [weak] [volatile] ptr P, T E, T N [syncscope] SUCC FAIL, align N`:
    // { the old value, whether it was E }. The pair is two values, which
    // extractvalue reads as a parameter's words are; success is old == E,
    // which a strong exchange guarantees (a weak one may also fail
    // spuriously, so reading it as strong is one of its outcomes).
    void readCmpXchg(String* res)
        {
        eat("weak");
        eat("volatile");
        IRValue* addr = typedOperand();
        eat(",");
        IRValue* e = typedOperand();
        eat(",");
        IRValue* nv = typedOperand();
        if (addr == (IRValue*)0 || e == (IRValue*)0 || nv == (IRValue*)0 || !atomicType(e.ty()))
            {
            fail("a cmpxchg of this type");
            return;
            }
        u32 o = atomicOrder();
        if (o == (u32)$FF)
            return;
        u32 of = atomicOrder();
        if (of == (u32)$FF)
            return;
        if (of > o)
            o = of;
        IRInsn* n = IRInsn.with(String.withCString("CmpXchg"));
        n.add(IROperand.useVal(asPtrTo(addr, e.ty())));
        n.add(IROperand.useVal(e));
        n.add(IROperand.useVal(nv));
        n.add(IROperand.immI((i64)o, String.withCString("I32")));
        IRValue* old = new IRValue(e.ty());
        atomicInsn(n, old);
        IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
        IRValue* ok = new IRValue(String.withCString("Bool"));
        cmp.setRes(ok);
        cmp.setPred(String.withCString("EQ"));
        cmp.add(IROperand.useVal(old));
        cmp.add(IROperand.useVal(e));
        _blk.add(cmp);
        Array* pair = new Array();
        pair.add((Object*)old);
        pair.add((Object*)ok);
        _aggParams.set((Hashable*)res, (Object*)pair);
        }

    // v as a pointer to `elemT` (LLVM's are untyped).
    IRValue* asPtrTo(IRValue* v, String* elemT)
        {
        String* want = ptrTo(elemT);
        if (v.ty().equals(want))
            return v;
        return emit(String.withCString("Bitcast"), want, IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
        }

    // ── instructions ─────────────────────────────────────────────────────

    void readInsn(String* full)
        {
        // The metadata attached after the operands (`, !dbg !29, !tbaa !20`)
        // is not read: the line ends where it starts.
        String* line = full;
        _full = full;
        for (u32 i = (u32)0; i + (u32)2 < full.byteLength(); i = i + (u32)1)
            if (full.byteAt(i) == (u8)',' && full.byteAt(i + (u32)1) == (u8)' ' && full.byteAt(i + (u32)2) == (u8)'!')
                {
                line = full.substringBytes((u32)0, i);
                break;
                }
        at(line);
        String* res = (String*)0;
        if (peek() == (u8)'%')
            {
            u32 save = _p;
            res = word();
            if (!eat("="))
                {
                _p = save;
                res = (String*)0;
                }
            }
        String* op = word();
        if (readVecInsn(res, op))
            return;
        if (op.equals(String.withCString("alloca")))
            {
            String* lt = llType();
            String* t = lt != (String*)0 ? irOf(lt) : (String*)0;
            // A literal struct (`alloca { double, double }`, C's _Complex),
            // or a small vector (`alloca <4 x float>`): a slot of its lanes,
            // which its loads and stores read a lane at a time.
            if (lt == (String*)0)
                {
                if (vecAt())
                    {
                    Array* el = vecType();
                    if (el != (Array*)0)
                        {
                        String* et = (String*)el.get((u32)0);
                        t = String.withFormat("Agg(%u)", _m.addLayout(IRLayout.array(et, el.count(), widthOf(et), alignOf(et))));
                        }
                    }
                else
                    {
                    String* lit = litStruct();
                    if (lit != (String*)0)
                        t = literalStructTy(lit);
                    }
                }
            // A local array (`alloca [256 x double]`, of arrays maybe): a
            // slot of all its innermost elements, which GEPs into it index.
            if (t == (String*)0 && lt != (String*)0 && lt.hasPrefix(String.withCString("[")))
                {
                Array* dims = new Array();
                String* leaf = arrayLeaf(lt, dims);
                if (leaf != (String*)0 && !leaf.equals(String.withCString("Void")) && dims.count() > (u32)0)
                    {
                    i64 all = (i64)1;
                    for (u32 d = (u32)0; d < dims.count(); d = d + (u32)1)
                        all = all * ((Number*)dims.get(d)).asI64();
                    if (all > (i64)0)
                        t = String.withFormat("Agg(%u)", _m.addLayout(IRLayout.array(leaf, (u32)all, widthOf(leaf), alignOf(leaf))));
                    }
                }
            if (t == (String*)0 || t.equals(String.withCString("Void")))
                {
                fail("an alloca of a type not read");
                return;
                }
            // `alloca T, iN <count>`: one T is the slot xcc reads. Any other
            // count — __builtin_alloca(n)'s run-time size, or a constant
            // many T under one T's type, which the slot's promotion would
            // read as one — leaves the function to clang.
            if (eat(",") && !eat("align"))
                {
                llType();
                if (!word().equals(String.withCString("1")))
                    {
                    fail("an alloca of more than one element");
                    return;
                    }
                }
            u32 pa = alignOf(t);
            if (pa < (u32)8)
                pa = (u32)8;
            _pinOff = (_pinOff + pa - (u32)1) / pa * pa;
            IRPinned* p = IRPinned.with(new IRValue(t), t, _pinOff, false);
            _pinOff = _pinOff + (widthOf(t) + (u32)7) / (u32)8 * (u32)8;
            _fn.addPinned(p);
            _pins.set((Hashable*)res, (Object*)p);
            return;
            }
        if (op.equals(String.withCString("load")))
            {
            // `load atomic volatile ... acquire` is the Microsoft C rule for
            // a volatile (clang for windows-msvc writes every volatile read
            // so), and on x86-64 an acquire load is a plain one: read as the
            // volatile read it stands for. Any other atomic is clang's.
            bool atom = eat("atomic");
            if (atom && !(_msvc && eat("volatile")))
                {
                readAtomicLoad(res);
                return;
                }
            // A volatile read stays one, exactly as written (#901): the msvc
            // form above is one too.
            bool vol = atom || eat("volatile");
            String* lt = llType();
            String* t = irOf(lt);
            // An odd-width integer: loaded wide, then masked to its width.
            i64 nb = t == (String*)0 ? narrowBits(lt) : (i64)0;
            if (nb != (i64)0)
                t = narrowIr(lt);
            eat(",");
            IRValue* addr = typedOperand();
            if (t == (String*)0 || addr == (IRValue*)0)
                {
                fail("a load not read");
                return;
                }
            if (nb != (i64)0 && !LlvmReader.isPow2((nb + (i64)7) / (i64)8))
                {
                IRValue* whole = loadPieces(addr, t, (u32)((nb + (i64)7) / (i64)8), vol);
                define(res, String.withCString("And"), t, IROperand.useVal(whole),
                       IROperand.immI(((i64)1 << nb) - (i64)1, t), (IROperand*)0, (String*)0);
                return;
                }
            if (nb != (i64)0)
                {
                addr = asPtrTo(addr, t);
                IRInsn* nld = IRInsn.with(String.withCString(vol ? "LoadVolatile" : "Load"));
                IRValue* raw = new IRValue(t);
                raw.setTy(t);
                IRValue* nmo = new IRValue(String.withCString("Mem"));
                nld.setRes(raw);
                nld.setMemRes(nmo);
                nld.add(IROperand.useVal(addr));
                nld.add(IROperand.useVal(_mem));
                _blk.add(nld);
                _mem = nmo;
                define(res, String.withCString("And"), t, IROperand.useVal(raw),
                       IROperand.immI(((i64)1 << nb) - (i64)1, t), (IROperand*)0, (String*)0);
                return;
                }
            addr = asPtrTo(addr, t);
            IRInsn* ld = IRInsn.with(String.withCString(vol ? "LoadVolatile" : "Load"));
            IRValue* r = valNamed(res, t);
            r.setTy(t);
            IRValue* mo = new IRValue(String.withCString("Mem"));
            ld.setRes(r);
            ld.setMemRes(mo);
            ld.add(IROperand.useVal(addr));
            ld.add(IROperand.useVal(_mem));
            if (IRType.isPtr(t) && _vecTags != (Map*)0 && _vecTags.count() > (u32)0)
                {
                u32 tg = _full.byteIndexOf(String.withCString(", !tbaa !"));
                if (tg != String.notFound())
                    {
                    u32 b = tg + (u32)9; // past ", !tbaa !"
                    u32 e = b;
                    while (e < _full.byteLength() && _full.byteAt(e) >= (u8)'0' && _full.byteAt(e) <= (u8)'9')
                        e = e + (u32)1;
                    if (_vecTags.get((Hashable*)_full.substringBytes(b, e - b)) != (Object*)0)
                        ld.setVecBegin(true);
                    }
                }
            _blk.add(ld);
            _mem = mo;
            return;
            }
        if (op.equals(String.withCString("store")))
            {
            // `store atomic volatile ... release`, as the load (a release
            // store is a plain one on x86-64). A seq_cst store needs a fence a
            // plain store does not have, and any other atomic is clang's.
            bool atom = eat("atomic");
            if (atom && (!_msvc || _s.contains(String.withCString(" seq_cst")) || !eat("volatile")))
                {
                readAtomicStore();
                return;
                }
            bool vol = atom || eat("volatile");
            String* vt = llType();
            String* vir = irOf(vt);
            i64 nb = vir == (String*)0 ? narrowBits(vt) : (i64)0;
            IRValue* v = (IRValue*)0;
            if (vir != (String*)0)
                {
                skipAttrs();
                v = operand(vir);
                }
            else if (nb != (i64)0)
                {
                // An odd-width integer: stored as its masked wide value.
                vir = narrowIr(vt);
                skipAttrs();
                v = operand(vir);
                if (v != (IRValue*)0)
                    v = narrowMask(v, vir, nb);
                }
            else
                fail("an operand of a type not read");
            eat(",");
            IRValue* addr = typedOperand();
            if (v == (IRValue*)0 || addr == (IRValue*)0)
                {
                fail("a store not read");
                return;
                }
            if (nb != (i64)0 && !LlvmReader.isPow2((nb + (i64)7) / (i64)8))
                {
                storePieces(addr, v, vir, (u32)((nb + (i64)7) / (i64)8), vol);
                return;
                }
            addr = asPtrTo(addr, v.ty());
            IRInsn* st = IRInsn.with(String.withCString(vol ? "StoreVolatile" : "Store"));
            IRValue* mo = new IRValue(String.withCString("Mem"));
            st.add(IROperand.useVal(addr));
            st.add(IROperand.useVal(v));
            st.add(IROperand.useVal(_mem));
            st.setMemRes(mo);
            _blk.add(st);
            _mem = mo;
            return;
            }
        if (op.equals(String.withCString("atomicrmw")))
            {
            readAtomicRmw(res);
            return;
            }
        if (op.equals(String.withCString("cmpxchg")))
            {
            readCmpXchg(res);
            return;
            }
        if (op.equals(String.withCString("fence")))
            {
            bool single = atomicScope();
            u32 o = atomicOrder();
            if (o == (u32)$FF)
                return;
            IRInsn* f = IRInsn.with(String.withCString("Fence"));
            f.add(IROperand.immI((i64)o, String.withCString("I32")));
            f.add(IROperand.immI(single ? (i64)1 : (i64)0, String.withCString("I32")));
            atomicInsn(f, (IRValue*)0);
            return;
            }
        if (op.equals(String.withCString("getelementptr")))
            {
            readGep(res);
            return;
            }
        String* bin = binOp(op);
        if (bin != (String*)0)
            {
            // flags: nsw nuw exact disjoint fast and the like. `contract` (or
            // `fast`) on a float add or subtract is the C source asking for
            // fused multiply-adds (-ffp-contract=fast): kept as the IR's own
            // `contract`, which the x86-64 back end fuses (owner, 2026-10-26: C
            // stays exact unless asked; clang's default `on` writes
            // llvm.fmuladd instead, read below as a plain multiply and add).
            bool contract = false;
            while (true)
                {
                if (eat("contract") || eat("fast"))
                    {
                    contract = true;
                    continue;
                    }
                // `or disjoint`: no bit set in both, so the same value as an
                // Add -- the index form xc lowers (clang's -O1 writes i*M + k,
                // M a power of two, as (i << s) | k), which the optimiser's
                // affine matchers take. Bit by bit and lane by lane, so a
                // vector or an i1 `or disjoint` is its Add too. A plain `or`
                // stays an Or; eat() takes the flag only as a whole word.
                if (eat("disjoint"))
                    {
                    if (bin.equals(String.withCString("Or")))
                        bin = String.withCString("Add");
                    continue;
                    }
                if (eat("nsw") || eat("nuw") || eat("exact") || eat("nnan")
                    || eat("ninf") || eat("nsz") || eat("arcp") || eat("afn") || eat("reassoc"))
                    continue;
                break;
                }
            String* cpred = contract && (bin.equals(String.withCString("FAdd")) || bin.equals(String.withCString("FSub")))
                            ? String.withCString("contract") : (String*)0;
            String* blt = llType();
            String* t = irOf(blt);
            // half / bfloat: worked in f32 and rounded once, C's _Float16 rule.
            if (LlvmReader.isHalfTy(blt))
                {
                IRValue* ha = operand(t);
                eat(",");
                IRValue* hb = operand(t);
                if (ha == (IRValue*)0 || hb == (IRValue*)0 || !haveFloatPack())
                    {
                    fail("an arithmetic instruction not read");
                    return;
                    }
                IRValue* fa = halfToF32(ha, blt, (String*)0);
                IRValue* fb = halfToF32(hb, blt, (String*)0);
                IRValue* fr = emit(bin, String.withCString("F32"), IROperand.useVal(fa), IROperand.useVal(fb), (IROperand*)0);
                halfFromFloat(fr, blt, res);
                return;
                }
            IRValue* a = operand(t);
            eat(",");
            // `xor x, -1` is C's ~x (LLVM has no not): read as xc's Not, so the
            // vectoriser's not and the bit selects built from it apply.
            ws();
            bool allOnes = false;
            if (bin.equals(String.withCString("Xor")) && _p + (u32)2 <= _s.byteLength()
                && _s.byteAt(_p) == (u8)'-' && _s.byteAt(_p + (u32)1) == (u8)'1')
                {
                u8 nx = _p + (u32)2 < _s.byteLength() ? _s.byteAt(_p + (u32)2) : (u8)0;
                allOnes = !(nx >= (u8)'0' && nx <= (u8)'9');
                }
            IRValue* b = operand(t);
            if (t == (String*)0 || a == (IRValue*)0 || b == (IRValue*)0)
                {
                fail("an arithmetic instruction not read");
                return;
                }
            if (allOnes)
                {
                define(res, String.withCString("Not"), t, IROperand.useVal(a), (IROperand*)0, (IROperand*)0, (String*)0);
                return;
                }
            // a + (-b) is a - b (clang writes x*x - y*y as an fmuladd or an
            // fadd of an fneg).
            if (bin.equals(String.withCString("FAdd")))
                {
                IRValue* nb = (IRValue*)_negOf.get((Hashable*)b);
                IRValue* na = (IRValue*)_negOf.get((Hashable*)a);
                if (nb != (IRValue*)0)
                    {
                    define(res, String.withCString("FSub"), t, IROperand.useVal(a), IROperand.useVal(nb), (IROperand*)0, cpred);
                    return;
                    }
                if (na != (IRValue*)0)
                    {
                    define(res, String.withCString("FSub"), t, IROperand.useVal(b), IROperand.useVal(na), (IROperand*)0, cpred);
                    return;
                    }
                }
            define(res, bin, t, IROperand.useVal(a), IROperand.useVal(b), (IROperand*)0, cpred);
            return;
            }
        if (op.equals(String.withCString("fneg")))
            {
            eatFastMath();
            String* nlt = llType();
            String* t = irOf(nlt);
            IRValue* a = operand(t);
            if (a == (IRValue*)0)
                return;
            // A half's negation flips its sign bit.
            if (LlvmReader.isHalfTy(nlt))
                {
                define(res, String.withCString("Xor"), t, IROperand.useVal(a), IROperand.immI((i64)$8000, t), (IROperand*)0, (String*)0);
                return;
                }
            define(res, String.withCString("FNeg"), t, IROperand.useVal(a), (IROperand*)0, (IROperand*)0, (String*)0);
            IRValue* r = valNamed(res, t);
            if (r != (IRValue*)0)
                _negOf.set((Hashable*)r, (Object*)a);
            return;
            }
        if (op.equals(String.withCString("icmp")) || op.equals(String.withCString("fcmp")))
            {
            while (eat("fast") || eat("contract") || eat("nnan") || eat("ninf") || eat("nsz") || eat("arcp")
                   || eat("afn") || eat("reassoc") || eat("samesign"))
                {
                }
            String* pred = word().uppercased();
            String* clt = llType();
            String* t = irOf(clt);
            // Odd-width integers, held masked: equality and the unsigned
            // orders are the wide compare's; a signed one is clang's.
            if (t == (String*)0 && narrowBits(clt) != (i64)0 && op.equals(String.withCString("icmp"))
                && (pred.equals(String.withCString("EQ")) || pred.equals(String.withCString("NE"))
                    || pred.equals(String.withCString("ULT")) || pred.equals(String.withCString("ULE"))
                    || pred.equals(String.withCString("UGT")) || pred.equals(String.withCString("UGE"))))
                t = narrowIr(clt);
            IRValue* a = operand(t);
            eat(",");
            IRValue* b = operand(t);
            if (t == (String*)0 || a == (IRValue*)0 || b == (IRValue*)0)
                {
                fail("a compare not read");
                return;
                }
            // Both sides masked, so a constant written negative (`i2 -1`)
            // is the value a masked load gives (3), not its wide pattern.
            if (irOf(clt) == (String*)0 && narrowBits(clt) != (i64)0)
                {
                a = narrowMask(a, t, narrowBits(clt));
                b = narrowMask(b, t, narrowBits(clt));
                }
            // half / bfloat: compared as the f32s that hold them exactly.
            if (LlvmReader.isHalfTy(clt))
                {
                if (!haveFloatPack())
                    return;
                a = halfToF32(a, clt, (String*)0);
                b = halfToF32(b, clt, (String*)0);
                }
            // The unordered float compares (true when either side is NaN):
            // the negation of the ordered complement, `une` as !(a oeq b),
            // `ult` as !(a oge b) and so on; `ord` as (a oeq a) & (b oeq b),
            // `uno` its negation. Every back end and par lowering knows the
            // ordered ones; an unordered one reached arm64's condition table
            // as `eq`, so C's `x != y` (clang's `fcmp une`) was x == y.
            if (op.equals(String.withCString("fcmp")))
                {
                String* ord = (String*)0;
                if (pred.equals(String.withCString("UNE"))) ord = String.withCString("OEQ");
                else if (pred.equals(String.withCString("UEQ"))) ord = String.withCString("ONE");
                else if (pred.equals(String.withCString("ULT"))) ord = String.withCString("OGE");
                else if (pred.equals(String.withCString("ULE"))) ord = String.withCString("OGT");
                else if (pred.equals(String.withCString("UGT"))) ord = String.withCString("OLE");
                else if (pred.equals(String.withCString("UGE"))) ord = String.withCString("OLT");
                String* boolT = String.withCString("Bool");
                if (pred.equals(String.withCString("TRUE")) || pred.equals(String.withCString("FALSE")))
                    {
                    define(res, String.withCString("Const"), boolT,
                           IROperand.immI(pred.equals(String.withCString("TRUE")) ? (i64)1 : (i64)0, boolT), (IROperand*)0, (IROperand*)0, (String*)0);
                    return;
                    }
                if (pred.equals(String.withCString("ORD")) || pred.equals(String.withCString("UNO")))
                    {
                    IRValue* aa = emitPred(String.withCString("FCmp"), boolT, a, a, String.withCString("OEQ"));
                    IRValue* bb = emitPred(String.withCString("FCmp"), boolT, b, b, String.withCString("OEQ"));
                    if (pred.equals(String.withCString("ORD")))
                        {
                        define(res, String.withCString("And"), boolT, IROperand.useVal(aa), IROperand.useVal(bb), (IROperand*)0, (String*)0);
                        return;
                        }
                    IRValue* both = emit(String.withCString("And"), boolT, IROperand.useVal(aa), IROperand.useVal(bb), (IROperand*)0);
                    define(res, String.withCString("Xor"), boolT, IROperand.useVal(both), IROperand.immI((i64)1, boolT), (IROperand*)0, (String*)0);
                    return;
                    }
                if (ord != (String*)0)
                    {
                    IRValue* o = emitPred(String.withCString("FCmp"), boolT, a, b, ord);
                    define(res, String.withCString("Xor"), boolT, IROperand.useVal(o), IROperand.immI((i64)1, boolT), (IROperand*)0, (String*)0);
                    return;
                    }
                }
            define(res, String.withCString(op.equals(String.withCString("icmp")) ? "ICmp" : "FCmp"), String.withCString("Bool"),
                   IROperand.useVal(a), IROperand.useVal(b), (IROperand*)0, pred);
            return;
            }
        String* cast = castOp(op);
        if (cast != (String*)0)
            {
            // `uitofp nneg`: clang knows the operand is not negative (a
            // negative one is poison), so the signed conversion gives the
            // same value in one instruction, not the unsigned 64-bit sequence
            // (perlin.cpp's (float)(i % W) on a size_t, #705).
            if (eat("nneg") && cast.equals(String.withCString("UIToFp")))
                cast = String.withCString("SIToFp");
            // trunc's `nuw` / `nsw` (LLVM 19): promises, nothing to compute.
            eat("nuw");
            eat("nsw");
            String* slt = llType();
            // To or from an odd-width integer (held masked): a truncation to
            // one is a mask in its wide type, a zero extension of one is the
            // wide value's, and a truncation between two is the narrower
            // mask. A sign extension or a truncation to i1 stays clang's.
            i64 snb = irOf(slt) == (String*)0 ? narrowBits(slt) : (i64)0;
            if (snb != (i64)0 || narrowBits(castDest()) != (i64)0)
                {
                readNarrowCast(res, cast, slt, snb);
                return;
                }
            IRValue* a = (IRValue*)0;
            if (irOf(slt) == (String*)0)
                fail("an operand of a type not read");
            else
                {
                skipAttrs();
                a = operand(irOf(slt));
                }
            if (!eat("to"))
                {
                fail("a cast not read");
                return;
                }
            String* dlt = llType();
            String* t = irOf(dlt);
            if (a == (IRValue*)0 || t == (String*)0)
                {
                fail("a cast not read");
                return;
                }
            // To or from a half or bfloat (bitcast aside, a pattern's own
            // move): FloatPack's conversions, each rounding once.
            if ((LlvmReader.isHalfTy(slt) || LlvmReader.isHalfTy(dlt)) && !cast.equals(String.withCString("Bitcast")))
                {
                readHalfCast(res, cast, a, slt, t, dlt);
                return;
                }
            // `sext i1 %b`: all ones when b is true (libstdc++'s deque counts
            // its nodes with one), 0 - zext(b); a Bool's SExt widened 1.
            if (cast.equals(String.withCString("SExt")) && a.ty().equals(String.withCString("Bool")))
                {
                IRValue* z = emit(String.withCString("ZExt"), t, IROperand.useVal(a), (IROperand*)0, (IROperand*)0);
                IRValue* zero = emit(String.withCString("Const"), t, IROperand.immI((i64)0, t), (IROperand*)0, (IROperand*)0);
                define(res, String.withCString("Sub"), t, IROperand.useVal(zero), IROperand.useVal(z), (IROperand*)0, (String*)0);
                return;
                }
            // C's integers are read as signed types, and a back end widens
            // an I8 or I16 by the extension its type implies (a byte loaded
            // sign-extended stays so): C's zext of one is the widening with
            // the high bits cleared. (An xc u8 is a U8, and never needs it.)
            if (cast.equals(String.withCString("ZExt"))
                && (a.ty().equals(String.withCString("I8")) || a.ty().equals(String.withCString("I16"))))
                {
                IRValue* w = emit(cast, t, IROperand.useVal(a), (IROperand*)0, (IROperand*)0);
                i64 mask = a.ty().equals(String.withCString("I8")) ? (i64)255 : (i64)65535;
                define(res, String.withCString("And"), t, IROperand.useVal(w), IROperand.immI(mask, t), (IROperand*)0, (String*)0);
                return;
                }
            // `trunc iN %x to i1` is the low bit: written (x & 1) != 0, the
            // Bool every consumer reads alike (a Trunc to Bool read as x != 0).
            if (cast.equals(String.withCString("Trunc")) && t.equals(String.withCString("Bool")))
                {
                IRValue* lowBit = emit(String.withCString("And"), a.ty(), IROperand.useVal(a), IROperand.immI((i64)1, a.ty()), (IROperand*)0);
                IRValue* zero = emit(String.withCString("Const"), a.ty(), IROperand.immI((i64)0, a.ty()), (IROperand*)0, (IROperand*)0);
                define(res, String.withCString("ICmp"), t, IROperand.useVal(lowBit), IROperand.useVal(zero), (IROperand*)0,
                       String.withCString("NE"));
                return;
                }
            // C leaves a float-to-integer cast out of range undefined, so
            // the conversion needs no check of the result (xc's FpToUI gives
            // 0 there, at five instructions a conversion on x86-64).
            String* how = (cast.equals(String.withCString("FpToSI")) || cast.equals(String.withCString("FpToUI")))
                ? String.withCString("unchecked") : (String*)0;
            define(res, cast, t, IROperand.useVal(a), (IROperand*)0, (IROperand*)0, how);
            return;
            }
        // extractvalue of an aggregate parameter: that word.
        if (op.equals(String.withCString("extractvalue")))
            {
            aggType();
            ws();
            String* an = word();
            eat(",");
            ws();
            u32 k0 = _p;
            while (_p < _s.byteLength() && _s.byteAt(_p) >= (u8)'0' && _s.byteAt(_p) <= (u8)'9')
                _p = _p + (u32)1;
            Array* vs = (Array*)_aggParams.get((Hashable*)an);
            u32 k = _p > k0 ? (u32)LlvmReader.decimal(_s.substringBytes(k0, _p - k0)) : (u32)$FFFFFFFF;
            if (vs == (Array*)0 || k >= vs.count() || vs.get(k) == (Object*)0)
                {
                fail("an extractvalue not read");
                return;
                }
            // A name used before this line (a loop's phi of it) already has
            // its value: that value is made a copy of the part.
            if (_vals.get((Hashable*)res) != (Object*)0)
                {
                IRValue* part = (IRValue*)vs.get(k);
                define(res, String.withCString("Bitcast"), part.ty(), IROperand.useVal(part), (IROperand*)0, (IROperand*)0, (String*)0);
                return;
                }
            _vals.set((Hashable*)res, vs.get(k));
            return;
            }
        if (op.equals(String.withCString("select")))
            {
            eatFastMath();
            IRValue* c = typedOperand();
            eat(",");
            IRValue* a = typedOperand();
            eat(",");
            IRValue* b = typedOperand();
            if (c == (IRValue*)0 || a == (IRValue*)0 || b == (IRValue*)0)
                {
                fail("a select not read");
                return;
                }
            define(res, String.withCString("Select"), a.ty(), IROperand.useVal(c), IROperand.useVal(a), IROperand.useVal(b), (String*)0);
            return;
            }
        if (op.equals(String.withCString("phi")))
            {
            eatFastMath();
            ws();
            if (peek() == (u8)'{')
                {
                readPairPhi(res);
                return;
                }
            // An odd-width integer is held in the next standard width with
            // its upper bits clear (narrowIr), and a phi only moves it, so it
            // keeps that. A type the reader holds in no form (an i128) leaves
            // the function to clang: a phi of no type crashed later (#1672).
            String* plt = llType();
            String* t = irOf(plt);
            if (t == (String*)0 && LlvmReader.narrowBits(plt) != (i64)0)
                t = LlvmReader.narrowIr(plt);
            if (t == (String*)0)
                {
                fail("a phi of a type not held");
                return;
                }
            IRInsn* phi = IRInsn.with(String.withCString("Phi"));
            IRValue* r = valNamed(res, t);
            r.setTy(t);
            phi.setRes(r);
            while (eat("["))
                {
                ws();
                // A value, unless it names a slot (an alloca: a std::list's
                // head), whose address is made in the predecessor below, as
                // a constant is.
                u32 vs = _p;
                bool slot = false;
                if (peek() == (u8)'%')
                    {
                    String* pn = word();
                    slot = _pins.get((Hashable*)pn) != (Object*)0;
                    _p = vs;
                    }
                if (peek() == (u8)'%' && !slot)
                    {
                    String* vn = word();
                    eat(",");
                    String* bn = word().substringFromByte((u32)1);
                    eat("]");
                    eat(",");
                    phi.add(IROperand.block(blockNamed(bn)));
                    phi.add(IROperand.useVal(valNamed(vn, t)));
                    continue;
                    }
                // A constant (`[ false, %land.lhs ]`, C's && and ||), or a
                // slot's address: made in the predecessor, where it flows from.
                // It ends at the first comma outside brackets: a constant
                // expression has its own (`getelementptr inbounds
                // inrange(-16, 24) (i8, ptr @vtable, i64 16)`, a thrown
                // exception's vtable).
                u32 cs = _p;
                i32 depth = (i32)0;
                while (_p < _s.byteLength() && (depth > (i32)0 || _s.byteAt(_p) != (u8)','))
                    {
                    u8 c = _s.byteAt(_p);
                    if (c == (u8)'(' || c == (u8)'[' || c == (u8)'{' || c == (u8)'<')
                        depth = depth + (i32)1;
                    else if (c == (u8)')' || c == (u8)']' || c == (u8)'}' || c == (u8)'>')
                        depth = depth - (i32)1;
                    _p = _p + (u32)1;
                    }
                u32 ce = _p;
                eat(",");
                String* bn = word().substringFromByte((u32)1);
                eat("]");
                eat(",");
                u32 resume = _p;
                String* line = _s;
                IRBlock* here = _blk;
                _blk = blockNamed(bn);
                at(line.substringBytes(cs, ce - cs));
                IRValue* cv = operand(t);
                if (cv != (IRValue*)0 && t != (String*)0 && !cv.ty().equals(t) && cv.ty().hasPrefix(String.withCString("Ptr("))
                    && t.hasPrefix(String.withCString("Ptr(")))
                    cv = emit(String.withCString("Bitcast"), t, IROperand.useVal(cv), (IROperand*)0, (IROperand*)0);
                at(line);
                _p = resume;
                _blk = here;
                if (cv == (IRValue*)0)
                    return;
                phi.add(IROperand.block(blockNamed(bn)));
                phi.add(IROperand.useVal(cv));
                }
            _blk.addPhi(phi);
            return;
            }
        if (op.equals(String.withCString("switch")))
            {
            readSwitch();
            return;
            }
        if (op.equals(String.withCString("br")))
            {
            if (eat("label"))
                {
                String* l = word().substringFromByte((u32)1);
                IRInsn* b = IRInsn.with(String.withCString("Branch"));
                b.add(IROperand.block(blockNamed(l)));
                _blk.setTerm(b);
                return;
                }
            IRValue* c = typedOperand();
            eat(",");
            eat("label");
            String* l1 = word().substringFromByte((u32)1);
            eat(",");
            eat("label");
            String* l2 = word().substringFromByte((u32)1);
            if (c == (IRValue*)0)
                return;
            IRInsn* b = IRInsn.with(String.withCString("CondBranch"));
            b.add(IROperand.useVal(c));
            b.add(IROperand.block(blockNamed(l1)));
            b.add(IROperand.block(blockNamed(l2)));
            _blk.setTerm(b);
            return;
            }
        if (op.equals(String.withCString("ret")))
            {
            IRInsn* r = IRInsn.with(String.withCString("Return"));
            if (eat("void"))
                {
                if (_sretParam != (IRValue*)0)
                    r.add(IROperand.useVal(_sretParam));
                }
            else if (_retPair != (Array*)0)
                {
                // The two words made into the aggregate the function returns.
                aggType();
                ws();
                String* an = word();
                Array* parts = (Array*)_aggParams.get((Hashable*)an);
                if (parts == (Array*)0)
                    {
                    fail("a return of a pair not read");
                    return;
                    }
                IRInsn* b = IRInsn.with(String.withCString("AggBuild"));
                for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
                    {
                    String* pt = (String*)_retPair.get(k);
                    IRValue* pv = k < parts.count() ? (IRValue*)parts.get(k) : (IRValue*)0;
                    if (pv == (IRValue*)0)
                        pv = emit(String.withCString("Const"), pt, IROperand.immI((i64)0, pt), (IROperand*)0, (IROperand*)0);
                    b.add(IROperand.useVal(pv));
                    }
                IRValue* av = new IRValue(_fn.ret());
                b.setRes(av);
                _blk.add(b);
                r.add(IROperand.useVal(av));
                }
            else
                {
                IRValue* v = typedOperand();
                if (v == (IRValue*)0)
                    return;
                String* rt = _fn.ret();
                if (v.ty() != (String*)0 && (rt.equals(String.withCString("U8")) || rt.equals(String.withCString("U16")))
                    && (v.ty().equals(String.withCString("I8")) || v.ty().equals(String.withCString("I16"))))
                    {
                    // The value widened with its high bits cleared, then
                    // narrowed to the unsigned type the function returns.
                    IRValue* w = emit(String.withCString("ZExt"), String.withCString("I32"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
                    i64 mask = v.ty().equals(String.withCString("I8")) ? (i64)255 : (i64)65535;
                    IRValue* m = emit(String.withCString("And"), String.withCString("I32"), IROperand.useVal(w), IROperand.immI(mask, String.withCString("I32")), (IROperand*)0);
                    v = emit(String.withCString("Trunc"), rt, IROperand.useVal(m), (IROperand*)0, (IROperand*)0);
                    }
                // A half leaves as C's carrier.
                if (_retHalf)
                    v = halfToCarrier(v);
                r.add(IROperand.useVal(v));
                }
            r.add(IROperand.useVal(_mem));
            _blk.setTerm(r);
            return;
            }
        // llvm.eh.typeid.for(ptr @ti): the selector a catch of that type
        // gets, which is its place in this function's type table (the back
        // end's, EhTypeId).
        if (_readHandlers && (op.equals(String.withCString("call")) || op.equals(String.withCString("tail")))
            && _s.contains(String.withCString("@llvm.eh.typeid.for")))
            {
            u32 fa = _s.byteIndexOf(String.withCString("@llvm.eh.typeid.for"));
            u32 pa = _s.byteIndexOf(String.withCString("("), fa);
            u32 at = pa == String.notFound() ? String.notFound() : _s.byteIndexOf(String.withCString("@"), pa);
            if (at == String.notFound())
                {
                fail("an eh.typeid.for not read");
                return;
                }
            u32 b = at + (u32)1;
            u32 e = b;
            while (e < _s.byteLength() && _s.byteAt(e) != (u8)')' && _s.byteAt(e) != (u8)',')
                e = e + (u32)1;
            IRInsn* ti = IRInsn.with(String.withCString("EhTypeId"));
            IRValue* r = valNamed(res, String.withCString("I32"));
            r.setTy(String.withCString("I32"));
            ti.setRes(r);
            ti.add(IROperand.sym(_s.substringBytes(b, e - b)));
            _blk.add(ti);
            return;
            }
        if (_readHandlers && op.equals(String.withCString("invoke")))
            {
            readInvoke(res);
            return;
            }
        if (_readHandlers && op.equals(String.withCString("landingpad")))
            {
            // { ptr, i32 }: the exception and its selector, which the
            // personality hands the pad in two registers.
            String* pt = String.withCString("Ptr(U8, unbanked)");
            IRInsn* lp = IRInsn.with(String.withCString("LandingPad"));
            IRValue* e = new IRValue(pt);
            lp.setRes(e);
            _blk.add(lp);
            IRInsn* sl = IRInsn.with(String.withCString("EhSelector"));
            IRValue* sv = new IRValue(String.withCString("I32"));
            sl.setRes(sv);
            _blk.add(sl);
            Array* pair = new Array();
            pair.add((Object*)e);
            pair.add((Object*)sv);
            aggDefined(res, pair);
            _lastPad = lp;
            // `landingpad { ptr, i32 } cleanup` on one line.
            if (_s.contains(String.withCString(" cleanup")))
                lp.add(IROperand.immI((i64)2, String.withCString("I32")));
            return;
            }
        if (op.equals(String.withCString("insertvalue")))
            {
            // insertvalue { ptr, i32 } <agg | poison | undef>, <ty> <v>, <k>
            // (a landing pad's, a pair a function returns, or `[N x iK]`
            // passed by value): the parts, as an aggregate parameter's.
            ws();
            u32 at0 = _p;
            String* aggT = llType();
            if (aggT == (String*)0)
                aggT = litStruct();
            Array* arrEl = aggT != (String*)0 ? LlvmReader.intArrayElems(aggT) : (Array*)0;
            if (!_readHandlers && arrEl == (Array*)0 && pairTy(aggT) == (String*)0)
                {
                _p = at0;
                fail("an insertvalue not read");
                return;
                }
            u32 nParts = arrEl != (Array*)0 ? arrEl.count() : (u32)2;
            ws();
            bool constBase = peek() == (u8)'[';
            Array* was = constBase ? constArrayParts() : (Array*)0;
            if (constBase && was == (Array*)0)
                return;
            String* base = constBase ? (String*)0 : word();
            if (base != (String*)0)
                was = (Array*)_aggParams.get((Hashable*)base);
            Array* pair = new Array();
            u32 have = was != (Array*)0 ? was.count() : (u32)0;
            for (u32 q = (u32)0; q < nParts; q = q + (u32)1)
                pair.add(q < have ? was.get(q) : (Object*)0);
            eat(",");
            IRValue* v = typedOperand();
            eat(",");
            ws();
            u32 k0 = _p;
            while (_p < _s.byteLength() && _s.byteAt(_p) >= (u8)'0' && _s.byteAt(_p) <= (u8)'9')
                _p = _p + (u32)1;
            u32 k = _p > k0 ? (u32)LlvmReader.decimal(_s.substringBytes(k0, _p - k0)) : (u32)$FFFFFFFF;
            if (v == (IRValue*)0 || k >= nParts)
                {
                fail("an insertvalue not read");
                return;
                }
            pair.set(k, (Object*)v);
            aggDefined(res, pair);
            return;
            }
        if (_readHandlers && op.equals(String.withCString("resume")))
            {
            // resume { ptr, i32 } %v: the exception goes on to the caller.
            aggType();
            ws();
            String* an = word();
            Array* pair = (Array*)_aggParams.get((Hashable*)an);
            if (pair == (Array*)0 || pair.get((u32)0) == (Object*)0)
                {
                fail("a resume not read");
                return;
                }
            IRInsn* r = IRInsn.with(String.withCString("Resume"));
            r.add(IROperand.useVal((IRValue*)pair.get((u32)0)));
            r.add(IROperand.useVal(_mem));
            _blk.setTerm(r);
            return;
            }
        if (op.equals(String.withCString("call")) || op.equals(String.withCString("tail")) || op.equals(String.withCString("notail")))
            {
            if (!op.equals(String.withCString("call")))
                eat("call");
            eatFastMath();
            readCall(res);
            return;
            }
        if (op.equals(String.withCString("unreachable")))
            {
            _blk.setTerm(IRInsn.with(String.withCString("Unreachable")));
            return;
            }
        // freeze: the value itself (xcc makes nothing of poison, so there is
        // nothing to pin down).
        if (op.equals(String.withCString("freeze")))
            {
            IRValue* a = typedOperand();
            if (a == (IRValue*)0)
                {
                fail("a freeze not read");
                return;
                }
            // The operand under the result's name; when a phi has named the
            // result already, an integer `or` with 0 makes it.
            if (_vals.get((Hashable*)res) == (Object*)0)
                {
                _vals.set((Hashable*)res, (Object*)a);
                return;
                }
            if (!a.ty().hasPrefix(String.withCString("I")) && !a.ty().hasPrefix(String.withCString("U")))
                {
                fail("a freeze not read (a value named before it is made)");
                return;
                }
            define(res, String.withCString("Or"), a.ty(), IROperand.useVal(a), IROperand.immI((i64)0, a.ty()), (IROperand*)0, (String*)0);
            return;
            }
        fail(String.withFormat("an instruction not read: %s", op.cString()).cString());
        }

    // The fast-math flags clang writes on float instructions (-ffp-contract=fast
    // puts `contract` on calls, phis, selects and compares too): read past.
    void eatFastMath()
        {
        while (eat("fast") || eat("contract") || eat("nnan") || eat("ninf") || eat("nsz") || eat("arcp")
               || eat("afn") || eat("reassoc"))
            {
            }
        }

    // r = op(a, b, c), the result named `res` (already referenced or not).
    void define(String* res, String* op, String* t, IROperand* a, IROperand* b, IROperand* c, String* pred)
        {
        IRInsn* n = IRInsn.with(op);
        IRValue* r = res != (String*)0 ? valNamed(res, t) : new IRValue(t);
        r.setTy(t);
        n.setRes(r);
        if (pred != (String*)0)
            n.setPred(pred);
        if (a != (IROperand*)0) n.add(a);
        if (b != (IROperand*)0) n.add(b);
        if (c != (IROperand*)0) n.add(c);
        _blk.add(n);
        }

    // llvm.<op>.f16 / .bf16 (readCall): `args` of the pack whose LLVM type is
    // rlt, the result named res.
    void readHalfIntrinsic(String* res, String* callee, Array* args, String* rlt)
        {
        String* sfx = rlt.equals(String.withCString("bfloat")) ? String.withCString(".bf16") : String.withCString(".f16");
        String* u = String.withCString("U16");
        if (callee.equals(String.withCString("@llvm.fabs").appending(sfx)) && args.count() == (u32)1)
            {
            define(res, String.withCString("And"), u, IROperand.useVal((IRValue*)args.get((u32)0)), IROperand.immI((i64)$7FFF, u), (IROperand*)0, (String*)0);
            return;
            }
        if (callee.equals(String.withCString("@llvm.copysign").appending(sfx)) && args.count() == (u32)2)
            {
            IRValue* mag = emit(String.withCString("And"), u, IROperand.useVal((IRValue*)args.get((u32)0)), IROperand.immI((i64)$7FFF, u), (IROperand*)0);
            IRValue* sgn = emit(String.withCString("And"), u, IROperand.useVal((IRValue*)args.get((u32)1)), IROperand.immI((i64)$8000, u), (IROperand*)0);
            define(res, String.withCString("Or"), u, IROperand.useVal(mag), IROperand.useVal(sgn), (IROperand*)0, (String*)0);
            return;
            }
        // sqrt in f32 rounded once to the pack is the correctly rounded root.
        if (callee.equals(String.withCString("@llvm.sqrt").appending(sfx)) && args.count() == (u32)1)
            {
            IRValue* f = halfToF32((IRValue*)args.get((u32)0), rlt, (String*)0);
            String* n = String.withCString("@sqrtf");
            if (_globals.get((Hashable*)n) == (Object*)0)
                {
                _globals.set((Hashable*)n, (Object*)String.withCString("sqrtf"));
                if (!hasSym(String.withCString("sqrtf")))
                    _m.addSym(IRSymbol.func(String.withCString("sqrtf"), String.withCString("(F32) -> F32"), false, true));
                }
            IRInsn* c = IRInsn.with(String.withCString("Call"));
            c.setCc(String.withCString("CallConv::Standard"));
            c.add(IROperand.sym((String*)_globals.get((Hashable*)n)));
            c.add(IROperand.useVal(f));
            c.add(IROperand.useVal(_mem));
            IRValue* r = new IRValue(String.withCString("F32"));
            c.setRes(r);
            IRValue* mo = new IRValue(String.withCString("Mem"));
            c.setMemRes(mo);
            _blk.add(c);
            _mem = mo;
            halfFromFloat(r, rlt, res);
            return;
            }
        // a * b + c: fused (C's default, setFuseMulAdd), the product and sum
        // are exact in f64 and the result rounds once; unfused, each rounds
        // to the pack in turn.
        if (callee.equals(String.withCString("@llvm.fmuladd").appending(sfx)) && args.count() == (u32)3)
            {
            IRValue* fa = halfToF32((IRValue*)args.get((u32)0), rlt, (String*)0);
            IRValue* fb = halfToF32((IRValue*)args.get((u32)1), rlt, (String*)0);
            IRValue* fc = halfToF32((IRValue*)args.get((u32)2), rlt, (String*)0);
            if (_fuseMulAdd)
                {
                String* d = String.withCString("F64");
                IRValue* da = emit(String.withCString("FpExt"), d, IROperand.useVal(fa), (IROperand*)0, (IROperand*)0);
                IRValue* db = emit(String.withCString("FpExt"), d, IROperand.useVal(fb), (IROperand*)0, (IROperand*)0);
                IRValue* dc = emit(String.withCString("FpExt"), d, IROperand.useVal(fc), (IROperand*)0, (IROperand*)0);
                IRValue* p = emit(String.withCString("FMul"), d, IROperand.useVal(da), IROperand.useVal(db), (IROperand*)0);
                IRValue* sum = emit(String.withCString("FAdd"), d, IROperand.useVal(p), IROperand.useVal(dc), (IROperand*)0);
                halfFromFloat(sum, rlt, res);
                return;
                }
            IRValue* p = emit(String.withCString("FMul"), String.withCString("F32"), IROperand.useVal(fa), IROperand.useVal(fb), (IROperand*)0);
            IRValue* pr = halfToF32(halfFromFloat(p, rlt, (String*)0), rlt, (String*)0);
            IRValue* sum = emit(String.withCString("FAdd"), String.withCString("F32"), IROperand.useVal(pr), IROperand.useVal(fc), (IROperand*)0);
            halfFromFloat(sum, rlt, res);
            return;
            }
        fail(String.withFormat("an intrinsic not read: %s", callee.cString()).cString());
        }

    // A cast with a half or bfloat on one side (readInsn): `a` of LLVM type
    // slt to IR type t (LLVM type dlt), named res. C leaves an out-of-range
    // float-to-integer conversion undefined, so that one is unchecked, as
    // for float.
    void readHalfCast(String* res, String* cast, IRValue* a, String* slt, String* t, String* dlt)
        {
        if (!haveFloatPack())
            return;
        if (LlvmReader.isHalfTy(slt))
            {
            // fpext to float or double; fptosi / fptoui to an integer.
            if (cast.equals(String.withCString("FpExt")) && t.equals(String.withCString("F32")))
                {
                halfToF32(a, slt, res);
                return;
                }
            IRValue* f = halfToF32(a, slt, (String*)0);
            if (cast.equals(String.withCString("FpExt")) && t.equals(String.withCString("F64")))
                {
                define(res, String.withCString("FpExt"), t, IROperand.useVal(f), (IROperand*)0, (IROperand*)0, (String*)0);
                return;
                }
            if (cast.equals(String.withCString("FpToSI")) || cast.equals(String.withCString("FpToUI")))
                {
                define(res, cast, t, IROperand.useVal(f), (IROperand*)0, (IROperand*)0, String.withCString("unchecked"));
                return;
                }
            fail("a cast of a half not read");
            return;
            }
        // fptrunc from float or double.
        if (cast.equals(String.withCString("FpTrunc")) && (a.ty().equals(String.withCString("F32")) || a.ty().equals(String.withCString("F64"))))
            {
            halfFromFloat(a, dlt, res);
            return;
            }
        // sitofp / uitofp: an integer, one rounding even from 64 bits.
        bool sg = cast.equals(String.withCString("SIToFp"));
        if (!sg && !cast.equals(String.withCString("UIToFp")))
            {
            fail("a cast to a half not read");
            return;
            }
        String* st = a.ty();
        IRValue* v = a;
        Array* args = new Array();
        if (st.equals(String.withCString("I64")) || st.equals(String.withCString("U64")))
            {
            if (!sg && !st.equals(String.withCString("U64")))
                v = emit(String.withCString("Bitcast"), String.withCString("U64"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
            args.add((Object*)v);
            fpkCall(sg ? "_xt_fpk_pack_i64" : "_xt_fpk_pack_u64", args, dlt, String.withCString("U16"), res);
            return;
            }
        if (st.equals(String.withCString("Bool")))
            {
            fail("a cast of an i1 to a half not read");
            return;
            }
        // A narrower integer widens by its signedness first.
        if (st.equals(String.withCString("I8")) || st.equals(String.withCString("I16")))
            {
            if (sg)
                v = emit(String.withCString("SExt"), String.withCString("I32"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
            else
                {
                IRValue* w = emit(String.withCString("ZExt"), String.withCString("I32"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
                v = emit(String.withCString("And"), String.withCString("I32"), IROperand.useVal(w),
                         IROperand.immI(st.equals(String.withCString("I8")) ? (i64)255 : (i64)65535, String.withCString("I32")), (IROperand*)0);
                }
            }
        else if (st.equals(String.withCString("U8")) || st.equals(String.withCString("U16")))
            v = emit(String.withCString("ZExt"), String.withCString("I32"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
        if (!sg)
            v = emit(String.withCString("Bitcast"), String.withCString("U32"), IROperand.useVal(v), (IROperand*)0, (IROperand*)0);
        args.add((Object*)v);
        fpkCall(sg ? "_xt_fpk_pack_i32" : "_xt_fpk_pack_u32", args, dlt, String.withCString("U16"), res);
        }

    static String* binOp(String* op)
        {
        if (op.equals(String.withCString("add"))) return String.withCString("Add");
        if (op.equals(String.withCString("sub"))) return String.withCString("Sub");
        if (op.equals(String.withCString("mul"))) return String.withCString("Mul");
        if (op.equals(String.withCString("sdiv"))) return String.withCString("SDiv");
        if (op.equals(String.withCString("udiv"))) return String.withCString("UDiv");
        if (op.equals(String.withCString("srem"))) return String.withCString("SRem");
        if (op.equals(String.withCString("urem"))) return String.withCString("URem");
        if (op.equals(String.withCString("shl"))) return String.withCString("Shl");
        if (op.equals(String.withCString("lshr"))) return String.withCString("LShr");
        if (op.equals(String.withCString("ashr"))) return String.withCString("AShr");
        if (op.equals(String.withCString("and"))) return String.withCString("And");
        if (op.equals(String.withCString("or"))) return String.withCString("Or");
        if (op.equals(String.withCString("xor"))) return String.withCString("Xor");
        if (op.equals(String.withCString("fadd"))) return String.withCString("FAdd");
        if (op.equals(String.withCString("fsub"))) return String.withCString("FSub");
        if (op.equals(String.withCString("fmul"))) return String.withCString("FMul");
        if (op.equals(String.withCString("fdiv"))) return String.withCString("FDiv");
        return (String*)0;
        }

    static String* castOp(String* op)
        {
        if (op.equals(String.withCString("sext"))) return String.withCString("SExt");
        if (op.equals(String.withCString("zext"))) return String.withCString("ZExt");
        if (op.equals(String.withCString("trunc"))) return String.withCString("Trunc");
        if (op.equals(String.withCString("sitofp"))) return String.withCString("SIToFp");
        if (op.equals(String.withCString("uitofp"))) return String.withCString("UIToFp");
        if (op.equals(String.withCString("fptosi"))) return String.withCString("FpToSI");
        if (op.equals(String.withCString("fptoui"))) return String.withCString("FpToUI");
        if (op.equals(String.withCString("fpext"))) return String.withCString("FpExt");
        if (op.equals(String.withCString("fptrunc"))) return String.withCString("FpTrunc");
        if (op.equals(String.withCString("bitcast"))) return String.withCString("Bitcast");
        if (op.equals(String.withCString("ptrtoint"))) return String.withCString("PtrToInt");
        if (op.equals(String.withCString("inttoptr"))) return String.withCString("IntToPtr");
        return (String*)0;
        }

    // `getelementptr [inbounds] T, ptr base, idx...`: an element of a scalar
    // array (one index), or of an array type (`[N x T]`, a first index of 0
    // then one more).
    void readGep(String* res)
        {
        eat("inbounds");
        eat("nuw");
        eat("nusw");
        IRValue* g = gepValue();
        if (g == (IRValue*)0)
            return;
        // The result takes the name: a use before this line made it already.
        IRValue* r = valNamed(res, g.ty());
        if (r != g)
            {
            IRInsn* last = (IRInsn*)_blk.insns().get(_blk.insns().count() - (u32)1);
            r.setTy(g.ty());
            last.setRes(r);
            }
        }

    i64 _fieldK;    // a GEP's second index when a constant, else -1

    // `T, ptr base, idx...` (after `getelementptr [inbounds]`): the
    // element's address.
    IRValue* gepValue(void)
        {
        String* t = llType();
        // A literal struct's field (`{ double, double }, ptr p, i32 0, i32 1`).
        String* litT = t == (String*)0 ? litStruct() : (String*)0;
        eat(",");
        IRValue* base = typedOperand();
        if (base == (IRValue*)0)
            return (IRValue*)0;
        Array* idx = new Array();
        Array* constK = new Array();   // per index: its constant value, or -1
        _fieldK = (i64)0 - (i64)1;
        while (eat(","))
            {
            // The second index of a struct's GEP is a constant field number;
            // so is the last of a field in an array of structs.
            i64 kc = (i64)0 - (i64)1;
                {
                u32 save = _p;
                String* it = llType();
                ws();
                u32 nb = _p;
                while (_p < _s.byteLength() && _s.byteAt(_p) >= (u8)'0' && _s.byteAt(_p) <= (u8)'9')
                    _p = _p + (u32)1;
                if (_p > nb && it != (String*)0 && (_p >= _s.byteLength() || _s.byteAt(_p) == (u8)',' || _s.byteAt(_p) == (u8)')'))
                    {
                    i64 k = (i64)0;
                    for (u32 q = nb; q < _p; q = q + (u32)1)
                        k = k * (i64)10 + (i64)(_s.byteAt(q) - (u8)'0');
                    kc = k;
                    if (idx.count() == (u32)1)
                        _fieldK = k;
                    }
                _p = save;
                }
            IRValue* i = typedOperand();
            if (i == (IRValue*)0)
                return (IRValue*)0;
            idx.add((Object*)i);
            constK.add((Object*)Number.withI64(kc));
            }
        String* elem = litT != (String*)0 ? literalStructTy(litT) : irOf(t);
        IRValue* ix = (IRValue*)0;
        // A field of a struct: `%struct.X, ptr p, i32 0, i32 k`, or of
        // element [i] of an array of them, `%struct.X, ptr p, i64 %i, i32 k`.
        if (elem != (String*)0 && elem.hasPrefix(String.withCString("Agg(")) && idx.count() == (u32)2
            && _fieldK >= (i64)0)
            {
            IRLayout* L = layoutOf(elem);
            if ((u32)_fieldK >= L.fieldCount())
                {
                fail("a getelementptr past a struct's fields");
                return (IRValue*)0;
                }
            String* ft = L.typeAt((u32)_fieldK);
            IRValue* sb = asPtrTo(base, elem);
            // The first index steps over whole structs (`T, ptr p, i64 %i,
            // i32 k` is p[i].k): element [i] first, unless it is 0.
            if (((Number*)constK.get((u32)0)).asI64() != (i64)0)
                sb = emit(String.withCString("ElementAddr"), ptrTo(elem), IROperand.useVal(sb),
                          IROperand.useVal((IRValue*)idx.get((u32)0)), (IROperand*)0);
            IRValue* fa = emit(String.withCString("FieldAddr"), ptrTo(ft), IROperand.useVal(sb),
                               IROperand.immI(_fieldK, String.withCString("U8")), (IROperand*)0);
            return fa;
            }
        if (elem != (String*)0 && idx.count() == (u32)1)
            ix = (IRValue*)idx.get((u32)0);
        else
            {
            // An array, of arrays maybe (C's `int a[R][C]`): the element is
            // the innermost scalar or struct, and the indices after the first
            // make one index into it, each times the elements its level
            // spans. A row's address (fewer indices) points at its first
            // element; the GEP into the row then indexes from there.
            Array* dims = new Array();
            elem = arrayLeaf(t, dims);
            // A field of an element of an array of structs (`[N x %struct.S],
            // ptr p, i64 0, i64 i, i32 k`): the element's address, then the
            // field's.
            i64 lastK = constK.count() > (u32)0 ? ((Number*)constK.get(constK.count() - (u32)1)).asI64() : (i64)-1;
            if (elem != (String*)0 && elem.hasPrefix(String.withCString("Agg(")) && idx.count() == dims.count() + (u32)2
                && lastK >= (i64)0 && !layoutOf(elem).isArray())
                {
                IRLayout* SL = layoutOf(elem);
                if ((u32)lastK >= SL.fieldCount())
                    {
                    fail("a getelementptr past a struct's fields");
                    return (IRValue*)0;
                    }
                idx.removeLast();
                IRValue* ea = (IRValue*)0;
                for (u32 l = (u32)1; l < idx.count(); l = l + (u32)1)
                    {
                    IRValue* il = (IRValue*)idx.get(l);
                    i64 stride = (i64)1;
                    for (u32 d = l; d < dims.count(); d = d + (u32)1)
                        stride = stride * ((Number*)dims.get(d)).asI64();
                    IRValue* term = il;
                    if (stride != (i64)1)
                        term = emit(String.withCString("Mul"), il.ty(), IROperand.useVal(il), IROperand.immI(stride, il.ty()), (IROperand*)0);
                    if (ea == (IRValue*)0)
                        ea = term;
                    else if (term.ty().equals(ea.ty()))
                        ea = emit(String.withCString("Add"), ea.ty(), IROperand.useVal(ea), IROperand.useVal(term), (IROperand*)0);
                    else
                        {
                        fail("a getelementptr with indices of two widths");
                        return (IRValue*)0;
                        }
                    }
                IRValue* sb = asPtrTo(base, elem);
                IRValue* el = emit(String.withCString("ElementAddr"), ptrTo(elem), IROperand.useVal(sb), IROperand.useVal(ea), (IROperand*)0);
                return emit(String.withCString("FieldAddr"), ptrTo(SL.typeAt((u32)lastK)), IROperand.useVal(el),
                            IROperand.immI(lastK, String.withCString("U8")), (IROperand*)0);
                }
            if (elem == (String*)0 || idx.count() < (u32)2 || idx.count() > dims.count() + (u32)1)
                {
                fail("a getelementptr not read (a struct, or more indices)");
                return (IRValue*)0;
                }
            // The first index steps over whole arrays: only 0 is read.
            for (u32 l = (u32)1; l < idx.count(); l = l + (u32)1)
                {
                IRValue* il = (IRValue*)idx.get(l);
                i64 stride = (i64)1;
                for (u32 d = l; d < dims.count(); d = d + (u32)1)
                    stride = stride * ((Number*)dims.get(d)).asI64();
                IRValue* term = il;
                if (stride != (i64)1)
                    term = emit(String.withCString("Mul"), il.ty(), IROperand.useVal(il), IROperand.immI(stride, il.ty()), (IROperand*)0);
                if (ix == (IRValue*)0)
                    ix = term;
                else
                    {
                    if (!term.ty().equals(ix.ty()))
                        {
                        fail("a getelementptr with indices of two widths");
                        return (IRValue*)0;
                        }
                    ix = emit(String.withCString("Add"), ix.ty(), IROperand.useVal(ix), IROperand.useVal(term), (IROperand*)0);
                    }
                }
            }
        IRValue* b = asPtrTo(base, elem);
        return emit(String.withCString("ElementAddr"), ptrTo(elem), IROperand.useVal(b), IROperand.useVal(ix), (IROperand*)0);
        }

    // `call RET [(SIG)] @f(ARGS)`.
    // An aggregate's type: a literal struct (`{ ptr, i32 }`, a landing pad's)
    // skipped whole, anything else as llType reads it.
    void aggType(void)
        {
        ws();
        if (_p < _s.byteLength() && _s.byteAt(_p) == (u8)'{')
            {
            u32 depth = (u32)0;
            while (_p < _s.byteLength())
                {
                u8 c = _s.byteAt(_p);
                _p = _p + (u32)1;
                if (c == (u8)'{') depth = depth + (u32)1;
                else if (c == (u8)'}') { depth = depth - (u32)1; if (depth == (u32)0) break; }
                }
            return;
            }
        llType();
        }

    // A landing pad with phis (a value that differs by the invoke it came
    // from): nothing runs on the way from the throw to the pad, so no copy
    // can feed them there. Each invoke unwinds to a pad of its own instead,
    // the landing pad's two values made there, which goes on to the block:
    // its phis come from those pads, and two more join the exception and
    // the selector.
    void splitPhiPads(void)
        {
        u32 nb = _fn.blocks().count();
        for (u32 bi = (u32)0; bi < nb && !_bad; bi = bi + (u32)1)
            {
            IRBlock* pad = (IRBlock*)_fn.blocks().get(bi);
            if (pad.phis().count() == (u32)0 || pad.insns().count() < (u32)2)
                continue;
            IRInsn* lp = (IRInsn*)pad.insns().get((u32)0);
            IRInsn* sl = (IRInsn*)pad.insns().get((u32)1);
            if (!lp.op().equals(String.withCString("LandingPad")))
                continue;
            if (!sl.op().equals(String.withCString("EhSelector")))
                {
                fail("a landing pad with a phi");
                return;
                }
            // Every way in is an invoke's unwind edge.
            Array* preds = new Array();
            for (u32 k = (u32)0; k < nb; k = k + (u32)1)
                {
                IRBlock* ib = (IRBlock*)_fn.blocks().get(k);
                IRInsn* it = ib.term();
                if (it == (IRInsn*)0)
                    continue;
                for (u32 o = (u32)0; o < it.ops().count(); o = o + (u32)1)
                    {
                    IROperand* bo = (IROperand*)it.ops().get(o);
                    if (bo.kind() != (u8)OPK_BLOCK || bo.blk() != pad)
                        continue;
                    if (!it.isInvoke() || o + (u32)1 != it.ops().count())
                        {
                        fail("a landing pad with a phi");
                        return;
                        }
                    preds.add((Object*)ib);
                    }
                }
            Array* rest = new Array();
            for (u32 k = (u32)2; k < pad.insns().count(); k = k + (u32)1)
                rest.add(pad.insns().get(k));
            pad.insns().removeAll();
            pad.insns().addAll(rest);
            IRInsn* pe = IRInsn.with(String.withCString("Phi"));
            pe.setRes(lp.res());
            IRInsn* ps = IRInsn.with(String.withCString("Phi"));
            ps.setRes(sl.res());
            for (u32 k = (u32)0; k < preds.count(); k = k + (u32)1)
                {
                IRBlock* from = (IRBlock*)preds.get(k);
                IRBlock* own = new IRBlock(String.withFormat("%s_xcu%u", pad.name().cString(), k));
                IRInsn* lk = IRInsn.with(String.withCString("LandingPad"));
                for (u32 o = (u32)0; o < lp.ops().count(); o = o + (u32)1)
                    lk.add((IROperand*)lp.ops().get(o));
                IRValue* ek = new IRValue(lp.res().ty());
                lk.setRes(ek);
                own.add(lk);
                IRInsn* sk = IRInsn.with(String.withCString("EhSelector"));
                IRValue* svk = new IRValue(sl.res().ty());
                sk.setRes(svk);
                own.add(sk);
                IRInsn* br = IRInsn.with(String.withCString("Branch"));
                br.add(IROperand.block(pad));
                own.setTerm(br);
                _fn.addBlock(own);
                IRInsn* it = from.term();
                it.ops().set(it.ops().count() - (u32)1, (Object*)IROperand.block(own));
                for (u32 q = (u32)0; q < pad.phis().count(); q = q + (u32)1)
                    {
                    IRInsn* ph = (IRInsn*)pad.phis().get(q);
                    for (u32 o = (u32)0; o < ph.ops().count(); o = o + (u32)1)
                        {
                        IROperand* po = (IROperand*)ph.ops().get(o);
                        if (po.kind() == (u8)OPK_BLOCK && po.blk() == from)
                            ph.ops().set(o, (Object*)IROperand.block(own));
                        }
                    }
                pe.add(IROperand.block(own));
                pe.add(IROperand.useVal(ek));
                ps.add(IROperand.block(own));
                ps.add(IROperand.useVal(svk));
                }
            pad.addPhi(pe);
            pad.addPhi(ps);
            if (lp == _lastPad)
                _lastPad = (IRInsn*)0;
            }
        }

    // A landing pad's pair (`{ ptr, i32 }`: the exception and its selector)
    // is read as its two values.
    void aggDefined(String* res, Array* pair)
        {
        if (res != (String*)0)
            _aggParams.set((Hashable*)res, (Object*)pair);
        }

    // A phi of pairs names one made in a later block (`common.resume.op`):
    // its operands are filled in once the function is read (fixPairPhis).
    Array* _pairFixups;     // per entry: the phi, the operand's index, the pair's name, the part

    void fixPairPhis(void)
        {
        for (u32 i = (u32)0; i + (u32)3 < _pairFixups.count() && !_bad; i = i + (u32)4)
            {
            IRInsn* ph = (IRInsn*)_pairFixups.get(i);
            u32 at = ((Number*)_pairFixups.get(i + (u32)1)).asU32();
            Array* pair = (Array*)_aggParams.get((Hashable*)_pairFixups.get(i + (u32)2));
            u32 k = ((Number*)_pairFixups.get(i + (u32)3)).asU32();
            if (pair == (Array*)0 || pair.get(k) == (Object*)0)
                {
                fail("a phi of an aggregate not read (a part not made)");
                return;
                }
            ph.ops().set(at, (Object*)IROperand.useVal((IRValue*)pair.get(k)));
            }
        _pairFixups = new Array();
        }

    // `phi { ptr, i32 } [ %a, %b1 ], ...`: a phi of each part.
    void readPairPhi(String* res)
        {
        u32 t0 = _p;
        aggType();
        String* ty = _s.substringBytes(t0, _p - t0);
        if (!ty.equals(String.withCString("{ ptr, i32 }")) || res == (String*)0)
            {
            fail("a phi of an aggregate not read");
            return;
            }
        String* pt = String.withCString("Ptr(U8, unbanked)");
        String* it = String.withCString("I32");
        IRInsn* p0 = IRInsn.with(String.withCString("Phi"));
        IRInsn* p1 = IRInsn.with(String.withCString("Phi"));
        IRValue* r0 = new IRValue(pt);
        IRValue* r1 = new IRValue(it);
        p0.setRes(r0);
        p1.setRes(r1);
        while (eat("["))
            {
            ws();
            if (peek() != (u8)'%')
                {
                fail("a phi of an aggregate not read (a constant)");
                return;
                }
            String* vn = word();
            eat(",");
            String* bn = word().substringFromByte((u32)1);
            eat("]");
            eat(",");
            Array* have = (Array*)_aggParams.get((Hashable*)vn);
            p0.add(IROperand.block(blockNamed(bn)));
            p1.add(IROperand.block(blockNamed(bn)));
            if (have != (Array*)0 && have.get((u32)0) != (Object*)0 && have.get((u32)1) != (Object*)0)
                {
                p0.add(IROperand.useVal((IRValue*)have.get((u32)0)));
                p1.add(IROperand.useVal((IRValue*)have.get((u32)1)));
                continue;
                }
            // Made later: a stand-in until the function is read.
            p0.add(IROperand.useVal(new IRValue(pt)));
            p1.add(IROperand.useVal(new IRValue(it)));
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
                {
                IRInsn* ph = k == (u32)0 ? p0 : p1;
                _pairFixups.add((Object*)ph);
                _pairFixups.add((Object*)Number.with(ph.ops().count() - (u32)1));
                _pairFixups.add((Object*)vn);
                _pairFixups.add((Object*)Number.with(k));
                }
            }
        _blk.addPhi(p0);
        _blk.addPhi(p1);
        Array* pair = new Array();
        pair.add((Object*)r0);
        pair.add((Object*)r1);
        _aggParams.set((Hashable*)res, (Object*)pair);
        }

    // invoke <ret> @f(args): read as the call it is, which then ends the
    // block (an Invoke) once the next line names its two blocks. What the call
    // reading added after the call itself (a narrow result's widening) is the
    // normal successor's first work.
    void readInvoke(String* res)
        {
        u32 before = _blk.insns().count();
        readCall(res);
        if (_bad)
            return;
        if (_blk.insns().count() <= before)
            {
            fail("an invoke of an intrinsic");
            return;
            }
        // The call, after what its operands needed first (a constant
        // argument's Const), which stays before it.
        u32 at = before;
        while (at < _blk.insns().count() && !((IRInsn*)_blk.insns().get(at)).isCall())
            at = at + (u32)1;
        if (at >= _blk.insns().count())
            {
            fail("an invoke not read as a call");
            return;
            }
        IRInsn* c = (IRInsn*)_blk.insns().get(at);
        IRInsn* inv = IRInsn.with(String.withCString("Invoke"));
        inv.setCc(c.cc());
        for (u32 i = (u32)0; i < c.ops().count(); i = i + (u32)1)
            inv.add((IROperand*)c.ops().get(i));
        inv.setRes(c.res());
        inv.setMemRes(c.memRes());
        Array* after = new Array();
        for (u32 i = at + (u32)1; i < _blk.insns().count(); i = i + (u32)1)
            after.add(_blk.insns().get(i));
        while (_blk.insns().count() > at)
            _blk.insns().removeLast();
        _pendingInvoke = inv;
        _invokeAfter = after;
        }

    // A line that belongs to the instruction before it: an invoke's
    // `to label %a unwind label %b`, a landing pad's `catch ptr @ti`,
    // `catch ptr null`, `cleanup` or `filter …`. True when it was one.
    bool readHandlerLine(String* t)
        {
        if (_pendingInvoke != (IRInsn*)0 && t.hasPrefix(String.withCString("to label ")))
            {
            _s = t;
            _p = (u32)0;
            eat("to");
            eat("label");
            String* l1 = word().substringFromByte((u32)1);
            eat("unwind");
            eat("label");
            String* l2 = word();
            if (l2.hasSuffix(String.withCString(","))) l2 = l2.substringBytes((u32)0, l2.byteLength() - (u32)1);
            l2 = l2.substringFromByte((u32)1);
            if (l1.hasSuffix(String.withCString(","))) l1 = l1.substringBytes((u32)0, l1.byteLength() - (u32)1);
            IRBlock* nb = blockNamed(l1);
            _pendingInvoke.add(IROperand.block(nb));
            _pendingInvoke.add(IROperand.block(blockNamed(l2)));
            _blk.setTerm(_pendingInvoke);
            for (u32 i = _invokeAfter.count(); i > (u32)0; i = i - (u32)1)
                nb.insns().insert((u32)0, _invokeAfter.get(i - (u32)1));
            _pendingInvoke = (IRInsn*)0;
            _invokeAfter = new Array();
            return true;
            }
        if (_lastPad != (IRInsn*)0)
            {
            if (t.hasPrefix(String.withCString("cleanup")))
                {
                _lastPad.add(IROperand.immI((i64)2, String.withCString("I32")));
                return true;
                }
            if (t.hasPrefix(String.withCString("catch ")))
                {
                _lastPad.add(IROperand.immI((i64)0, String.withCString("I32")));
                u32 at = t.byteIndexOf(String.withCString("@"));
                if (at == String.notFound())
                    _lastPad.add(IROperand.immI((i64)0, String.withCString("I64"))); // catch (...)
                else
                    {
                    u32 e = at + (u32)1;
                    while (e < t.byteLength() && t.byteAt(e) != (u8)',' && t.byteAt(e) != (u8)' ')
                        e = e + (u32)1;
                    _lastPad.add(IROperand.sym(t.substringBytes(at + (u32)1, e - at - (u32)1)));
                    }
                return true;
                }
            // A dynamic exception specification: `filter [N x ptr] [ptr @a,
            // ptr @b]`, or `filter [0 x ptr] zeroinitializer` for throw().
            // Read as kind 1, the count, then each typeinfo; the back end
            // writes it into the LSDA's exception-spec table (#983).
            if (t.hasPrefix(String.withCString("filter ")))
                {
                Array* tys = new Array();
                u32 at = t.byteIndexOf(String.withCString("@"));
                while (at != String.notFound())
                    {
                    u32 e = at + (u32)1;
                    while (e < t.byteLength() && t.byteAt(e) != (u8)',' && t.byteAt(e) != (u8)' '
                           && t.byteAt(e) != (u8)']')
                        e = e + (u32)1;
                    tys.add((Object*)t.substringBytes(at + (u32)1, e - at - (u32)1));
                    at = t.byteIndexOf(String.withCString("@"), e);
                    }
                _lastPad.add(IROperand.immI((i64)1, String.withCString("I32")));
                _lastPad.add(IROperand.immI((i64)tys.count(), String.withCString("I32")));
                for (u32 k = (u32)0; k < tys.count(); k = k + (u32)1)
                    _lastPad.add(IROperand.sym((String*)tys.get(k)));
                return true;
                }
            }
        return false;
        }

    void readCall(String* res)
        {
        // The result's attributes (`call noundef double @f`, `call noundef
        // zeroext i1 @g`), zeroext among them.
        skipAttrs();
        bool zx = _sawZext;
        String* rlt = llType();
        if (rlt == (String*)0)
            rlt = litStruct();
        String* rt = irOf(rlt);
        // A pair result: the call's aggregate, its two words taken out after
        // it (an invoke's in its normal block) as the parts of the value.
        String* pairRt = rt == (String*)0 ? pairTy(rlt) : (String*)0;
        if (pairRt != (String*)0)
            rt = pairRt;
        if (rt == (String*)0)
            {
            fail("a call of a type not read");
            return;
            }
        // A function type for a variadic callee: `(ptr, ...)`.
        bool fnTy = peek() == (u8)'(';
        if (fnTy)
            skipParens();
        skipAttrs();
        ws();
        // An indirect call (a virtual function, a function pointer): through
        // the pointer, a CallIndirect (an Invoke whose callee is that value,
        // in a try), which follows the C convention for any callee that is
        // not variadic. A variadic one (its function type written) is clang's.
        IRValue* fptr = (IRValue*)0;
        String* callee = String.withCString("");
        if (peek() != (u8)'@')
            {
            if (fnTy || peek() != (u8)'%')
                {
                fail("an indirect call");
                return;
                }
            fptr = operand(irOf(String.withCString("ptr")));
            if (fptr == (IRValue*)0)
                return;
            }
        else
            callee = word();
        // Markers that mean nothing to xc: not even their operands are read
        // (an alloca's address taken for one would keep the slot in memory).
        if (callee.hasPrefix(String.withCString("@llvm.lifetime.")) || callee.hasPrefix(String.withCString("@llvm.dbg."))
            || callee.hasPrefix(String.withCString("@llvm.assume"))
            || callee.equals(String.withCString("@llvm.experimental.noalias.scope.decl")))
            return;
        Array* args = new Array();
        Array* zxArg = new Array();
        Array* argLl = new Array();     // each argument's LLVM type
        bool sretCall = false;
        bool aggArgs = false;           // an `[N x iK]` passed as its parts
        Array* byvalMarks = new Array(); // the byval arguments' marks for the callee
        if (eat("("))
            {
            while (more() && peek() != (u8)')')
                {
                String* alt = llType();
                String* at = irOf(alt);
                // `[2 x i64] %s`: a small struct passed by value (a std::span,
                // a string_view), its words in consecutive integer registers,
                // as such a parameter is read: its parts, one argument each.
                Array* elems = at == (String*)0 && alt != (String*)0 ? LlvmReader.intArrayElems(alt) : (Array*)0;
                if (elems != (Array*)0)
                    {
                    skipAttrs();
                    ws();
                    Array* parts = (Array*)0;
                    if (peek() == (u8)'[')
                        {
                        parts = constArrayParts();
                        if (parts == (Array*)0)
                            return;
                        }
                    else
                        {
                        String* an = word();
                        if (an.equals(String.withCString("zeroinitializer")) || an.equals(String.withCString("poison"))
                            || an.equals(String.withCString("undef")))
                            {
                            parts = new Array();
                            for (u32 q = (u32)0; q < elems.count(); q = q + (u32)1)
                                parts.add((Object*)0);
                            }
                        else
                            parts = (Array*)_aggParams.get((Hashable*)an);
                        }
                    if (parts == (Array*)0 || parts.count() != elems.count())
                        {
                        fail("an aggregate operand not read");
                        return;
                        }
                    for (u32 q = (u32)0; q < elems.count(); q = q + (u32)1)
                        {
                        String* et = irOf((String*)elems.get(q));
                        IRValue* pv = (IRValue*)parts.get(q);
                        if (pv == (IRValue*)0)
                            pv = emit(String.withCString("Const"), et, IROperand.immI((i64)0, et), (IROperand*)0, (IROperand*)0);
                        args.add((Object*)pv);
                        zxArg.add((Object*)Number.with((u32)0));
                        argLl.add(elems.get(q));
                        }
                    aggArgs = true;
                    eat(",");
                    continue;
                    }
                if (at == (String*)0)
                    {
                    fail("an operand of a type not read");
                    return;
                    }
                skipAttrs();
                bool z = _sawZext;
                if (_sawByval)
                    {
                    // `ptr byval(%T) align A %p` (x86-64 System V): the struct
                    // at p, passed as the value it copies; its mark on the
                    // callee's symbol puts it on the stack (X86_64.xc). Through a
                    // pointer or to a variadic function it is clang's.
                    String* bt = byvalType();
                    if (bt == (String*)0 || fptr != (IRValue*)0 || fnTy)
                        {
                        fail("a byval operand not read");
                        return;
                        }
                    byvalMarks.add((Object*)byvalMark(bt, args.count()));
                    IRValue* bp = operand(at);
                    if (bp == (IRValue*)0)
                        return;
                    IRInsn* bl = IRInsn.with(String.withCString("Load"));
                    IRValue* bv = new IRValue(bt);
                    IRValue* bmo = new IRValue(String.withCString("Mem"));
                    bl.setRes(bv);
                    bl.setMemRes(bmo);
                    bl.add(IROperand.useVal(asPtrTo(bp, bt)));
                    bl.add(IROperand.useVal(_mem));
                    _blk.add(bl);
                    _mem = bmo;
                    args.add((Object*)bv);
                    zxArg.add((Object*)Number.with((u32)0));
                    argLl.add((Object*)alt);
                    eat(",");
                    continue;
                    }
                if (_sawSret)
                    {
                    // First, and to a function of fixed arguments: a variadic
                    // one with a hidden result pointer is clang's.
                    if (args.count() != (u32)0 || fnTy)
                        {
                        fail(args.count() != (u32)0 ? "an sret operand after the first" : "an sret operand to a variadic function");
                        return;
                        }
                    sretCall = true;
                    }
                IRValue* a = operand(at);
                if (a == (IRValue*)0)
                    return;
                args.add((Object*)a);
                zxArg.add((Object*)Number.with(z ? (u32)1 : (u32)0));
                argLl.add((Object*)alt);
                eat(",");
                }
            }
        // Its parts are its registers only while every integer-class
        // argument is in one (x86-64 has 6; arm64 8): past that, clang's.
        if (aggArgs)
            {
            u32 gprs = (u32)0;
            for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
                if (!((IRValue*)args.get(i)).ty().hasPrefix(String.withCString("F")))
                    gprs = gprs + (u32)1;
            if (gprs > (u32)6 || fnTy)
                {
                fail("an aggregate operand past the integer registers");
                return;
                }
            }
        bool anyHalf = LlvmReader.isHalfTy(rlt);
        for (u32 i = (u32)0; i < argLl.count(); i = i + (u32)1)
            anyHalf = anyHalf || LlvmReader.isHalfTy((String*)argLl.get(i));
        if (anyHalf && !haveFloatPack())
            return;
        // The intrinsics of a half or bfloat: fabs and copysign on its sign
        // bit, sqrt and the multiply-add through f32 or f64.
        if (anyHalf && callee.hasPrefix(String.withCString("@llvm.")))
            {
            readHalfIntrinsic(res, callee, args, rlt);
            return;
            }
        // a * b + c: a multiply and an add, the add marked `contract` where C
        // fuses it (setFuseMulAdd).
        if (callee.hasPrefix(String.withCString("@llvm.fmuladd.")) && args.count() == (u32)3)
            {
            String* fpred = _fuseMulAdd ? String.withCString("contract") : (String*)0;
            if (fpred != (String*)0 && mulAddExact((IRValue*)args.get((u32)0), (IRValue*)args.get((u32)1),
                                                   (IRValue*)args.get((u32)2)))
                fpred = (String*)0;
            IRValue* p = emit(String.withCString("FMul"), rt, IROperand.useVal((IRValue*)args.get((u32)0)),
                              IROperand.useVal((IRValue*)args.get((u32)1)), (IROperand*)0);
            IRValue* addend = (IRValue*)args.get((u32)2);
            IRValue* nc = (IRValue*)_negOf.get((Hashable*)addend);
            if (nc != (IRValue*)0)
                define(res, String.withCString("FSub"), rt, IROperand.useVal(p), IROperand.useVal(nc), (IROperand*)0, fpred);
            else
                define(res, String.withCString("FAdd"), rt, IROperand.useVal(p), IROperand.useVal(addend),
                       (IROperand*)0, fpred);
            return;
            }
        // Integer min and max (clang's passes write a trip count as
        // smax(n, 0)): a compare and a select.
        String* mmPred = (String*)0;
        if (callee.hasPrefix(String.withCString("@llvm.smax.i"))) mmPred = String.withCString("SGT");
        else if (callee.hasPrefix(String.withCString("@llvm.smin.i"))) mmPred = String.withCString("SLT");
        else if (callee.hasPrefix(String.withCString("@llvm.umax.i"))) mmPred = String.withCString("UGT");
        else if (callee.hasPrefix(String.withCString("@llvm.umin.i"))) mmPred = String.withCString("ULT");
        if (mmPred != (String*)0 && args.count() == 2)
            {
            IRInsn* cmp = IRInsn.with(String.withCString("ICmp"));
            IRValue* cv = new IRValue(String.withCString("Bool"));
            cmp.setRes(cv);
            cmp.setPred(mmPred);
            cmp.add(IROperand.useVal((IRValue*)args.get(0)));
            cmp.add(IROperand.useVal((IRValue*)args.get(1)));
            _blk.add(cmp);
            define(res, String.withCString("Select"), rt, IROperand.useVal(cv), IROperand.useVal((IRValue*)args.get(0)),
                   IROperand.useVal((IRValue*)args.get(1)), (String*)0);
            return;
            }
        // Integer abs: x < 0 ? 0 - x : x.
        if (callee.hasPrefix(String.withCString("@llvm.abs.i")) && args.count() == 2)
            {
            IRValue* x = (IRValue*)args.get(0);
            IRValue* z0 = emit(String.withCString("Const"), rt, IROperand.immI((i64)0, rt), (IROperand*)0, (IROperand*)0);
            IRInsn* lt = IRInsn.with(String.withCString("ICmp"));
            IRValue* ltv = new IRValue(String.withCString("Bool"));
            lt.setRes(ltv);
            lt.setPred(String.withCString("SLT"));
            lt.add(IROperand.useVal(x));
            lt.add(IROperand.useVal(z0));
            _blk.add(lt);
            IRValue* ng = emit(String.withCString("Sub"), rt, IROperand.useVal(z0), IROperand.useVal(x), (IROperand*)0);
            define(res, String.withCString("Select"), rt, IROperand.useVal(ltv), IROperand.useVal(ng), IROperand.useVal(x), (String*)0);
            return;
            }
        // Bit counts and byte swaps of 32 and 64 bits, as arithmetic (a
        // block keeps its GPU form): ctpop bit-parallel; cttz(x) =
        // ctpop((x & -x) - 1); ctlz(x) = ctpop(~smear(x)); bswap by bytes.
        bool isPop = callee.hasPrefix(String.withCString("@llvm.ctpop.i"));
        bool isTz = callee.hasPrefix(String.withCString("@llvm.cttz.i"));
        bool isLz = callee.hasPrefix(String.withCString("@llvm.ctlz.i"));
        bool isSwap = callee.hasPrefix(String.withCString("@llvm.bswap.i"));
        if ((isPop || isTz || isLz || isSwap) && args.count() >= 1
            && (rt.equals(String.withCString("I32")) || rt.equals(String.withCString("I64"))
                || rt.equals(String.withCString("U32")) || rt.equals(String.withCString("U64"))))
            {
            bool w64 = rt.hasSuffix(String.withCString("64"));
            // Worked unsigned, where wrapping is defined (a GPU's C++ may
            // take 0 - INT_MIN as never happening), then given back as rt.
            String* ut = w64 ? String.withCString("U64") : String.withCString("U32");
            IRValue* x = (IRValue*)args.get(0);
            if (!x.ty().equals(ut))
                x = emit(String.withCString("Bitcast"), ut, IROperand.useVal(x), (IROperand*)0, (IROperand*)0);
            if (isSwap)
                {
                IRValue* acc = (IRValue*)0;
                u32 nb = w64 ? (u32)8 : (u32)4;
                for (u32 k = (u32)0; k < nb; k = k + (u32)1)
                    {
                    IRValue* byte = emit(String.withCString("And"), ut,
                                         IROperand.useVal(k == (u32)0 ? x : emit(String.withCString("LShr"), ut, IROperand.useVal(x), IROperand.immI((i64)(8 * k), ut), (IROperand*)0)),
                                         IROperand.immI((i64)255, ut), (IROperand*)0);
                    u32 sh = (nb - (u32)1 - k) * (u32)8;
                    IRValue* placed = sh == (u32)0 ? byte : emit(String.withCString("Shl"), ut, IROperand.useVal(byte), IROperand.immI((i64)sh, ut), (IROperand*)0);
                    acc = acc == (IRValue*)0 ? placed : emit(String.withCString("Or"), ut, IROperand.useVal(acc), IROperand.useVal(placed), (IROperand*)0);
                    }
                define(res, String.withCString("Bitcast"), rt, IROperand.useVal(acc), (IROperand*)0, (IROperand*)0, (String*)0);
                return;
                }
            IRValue* v = x;
            if (isTz)
                {
                IRValue* z0 = emit(String.withCString("Const"), ut, IROperand.immI((i64)0, ut), (IROperand*)0, (IROperand*)0);
                IRValue* ng = emit(String.withCString("Sub"), ut, IROperand.useVal(z0), IROperand.useVal(x), (IROperand*)0);
                IRValue* low = emit(String.withCString("And"), ut, IROperand.useVal(x), IROperand.useVal(ng), (IROperand*)0);
                v = emit(String.withCString("Sub"), ut, IROperand.useVal(low), IROperand.immI((i64)1, ut), (IROperand*)0);
                }
            else if (isLz)
                {
                u32 top = w64 ? (u32)32 : (u32)16;
                for (u32 sh = (u32)1; sh <= top; sh = sh * (u32)2)
                    v = emit(String.withCString("Or"), ut, IROperand.useVal(v),
                             IROperand.useVal(emit(String.withCString("LShr"), ut, IROperand.useVal(v), IROperand.immI((i64)sh, ut), (IROperand*)0)), (IROperand*)0);
                v = emit(String.withCString("Xor"), ut, IROperand.useVal(v), IROperand.immI((i64)-1, ut), (IROperand*)0);
                }
            i64 m1 = w64 ? (i64)$5555555555555555 : (i64)$55555555;
            i64 m2 = w64 ? (i64)$3333333333333333 : (i64)$33333333;
            i64 m4 = w64 ? (i64)$0F0F0F0F0F0F0F0F : (i64)$0F0F0F0F;
            i64 h01 = w64 ? (i64)$0101010101010101 : (i64)$01010101;
            IRValue* t1 = emit(String.withCString("And"), ut, IROperand.useVal(emit(String.withCString("LShr"), ut, IROperand.useVal(v), IROperand.immI((i64)1, ut), (IROperand*)0)), IROperand.immI(m1, ut), (IROperand*)0);
            IRValue* a1 = emit(String.withCString("Sub"), ut, IROperand.useVal(v), IROperand.useVal(t1), (IROperand*)0);
            IRValue* lo2 = emit(String.withCString("And"), ut, IROperand.useVal(a1), IROperand.immI(m2, ut), (IROperand*)0);
            IRValue* hi2 = emit(String.withCString("And"), ut, IROperand.useVal(emit(String.withCString("LShr"), ut, IROperand.useVal(a1), IROperand.immI((i64)2, ut), (IROperand*)0)), IROperand.immI(m2, ut), (IROperand*)0);
            IRValue* a2 = emit(String.withCString("Add"), ut, IROperand.useVal(lo2), IROperand.useVal(hi2), (IROperand*)0);
            IRValue* a3 = emit(String.withCString("And"), ut, IROperand.useVal(emit(String.withCString("Add"), ut, IROperand.useVal(a2),
                               IROperand.useVal(emit(String.withCString("LShr"), ut, IROperand.useVal(a2), IROperand.immI((i64)4, ut), (IROperand*)0)), (IROperand*)0)),
                               IROperand.immI(m4, ut), (IROperand*)0);
            IRValue* mu = emit(String.withCString("Mul"), ut, IROperand.useVal(a3), IROperand.immI(h01, ut), (IROperand*)0);
            IRValue* cnt = emit(String.withCString("LShr"), ut, IROperand.useVal(mu), IROperand.immI((i64)(w64 ? 56 : 24), ut), (IROperand*)0);
            define(res, String.withCString("Bitcast"), rt, IROperand.useVal(cnt), (IROperand*)0, (IROperand*)0, (String*)0);
            return;
            }
        // Funnel shifts (a rotate when both are one value):
        //   fshl(a, b, s) = s' ? a << s' | b >>u (w - s') : a
        //   fshr(a, b, s) = s' ? a << (w - s') | b >>u s' : b
        // with s' = s mod w, w the width.
        bool fshl = callee.hasPrefix(String.withCString("@llvm.fshl.i"));
        bool fshr = callee.hasPrefix(String.withCString("@llvm.fshr.i"));
        if ((fshl || fshr) && args.count() == 3)
            {
            i64 w = rt.equals(String.withCString("I8")) || rt.equals(String.withCString("U8")) ? (i64)8
                  : rt.equals(String.withCString("I16")) || rt.equals(String.withCString("U16")) ? (i64)16
                  : rt.equals(String.withCString("I32")) || rt.equals(String.withCString("U32")) ? (i64)32
                  : rt.equals(String.withCString("I64")) || rt.equals(String.withCString("U64")) ? (i64)64 : (i64)0;
            if (w == (i64)0)
                {
                fail(String.withFormat("an intrinsic not read: %s", callee.cString()).cString());
                return;
                }
            // A narrow width is worked in I32 on its zero-extended bits (an
            // I8 is kept sign-extended, so its logical shift right would not
            // bring in zeros), then truncated.
            String* ct = w < (i64)32 ? String.withCString("I32") : rt;
            i64 wmask = w < (i64)32 ? ((i64)1 << w) - (i64)1 : (i64)-1;
            IRValue* a = (IRValue*)args.get(0);
            IRValue* b = (IRValue*)args.get(1);
            IRValue* sv = (IRValue*)args.get(2);
            // A constant shift (a rotate by a literal, clang's form of
            // (x << 7) | (x >> 25)): the two shifts by immediates and no
            // select, the form the back ends make a rotate of and a par
            // block's lanes take.
            i64 k = constImm(sv);
            if (k >= (i64)0)
                {
                k = k & (w - (i64)1);
                if (k == (i64)0)
                    {
                    define(res, String.withCString("Bitcast"), rt, IROperand.useVal(fshl ? a : b), (IROperand*)0, (IROperand*)0, (String*)0);
                    return;
                    }
                if (w < (i64)32)
                    {
                    a = emit(String.withCString("And"), ct, IROperand.useVal(emit(String.withCString("ZExt"), ct, IROperand.useVal(a), (IROperand*)0, (IROperand*)0)), IROperand.immI(wmask, ct), (IROperand*)0);
                    b = emit(String.withCString("And"), ct, IROperand.useVal(emit(String.withCString("ZExt"), ct, IROperand.useVal(b), (IROperand*)0, (IROperand*)0)), IROperand.immI(wmask, ct), (IROperand*)0);
                    }
                IRValue* hk = emit(String.withCString("Shl"), ct, IROperand.useVal(a), IROperand.immI(fshl ? k : w - k, ct), (IROperand*)0);
                IRValue* lk = emit(String.withCString("LShr"), ct, IROperand.useVal(b), IROperand.immI(fshl ? w - k : k, ct), (IROperand*)0);
                if (w < (i64)32)
                    {
                    IRValue* wide = emit(String.withCString("Or"), ct, IROperand.useVal(hk), IROperand.useVal(lk), (IROperand*)0);
                    define(res, String.withCString("Trunc"), rt, IROperand.useVal(wide), (IROperand*)0, (IROperand*)0, (String*)0);
                    }
                else
                    define(res, String.withCString("Or"), rt, IROperand.useVal(hk), IROperand.useVal(lk), (IROperand*)0, (String*)0);
                return;
                }
            if (w < (i64)32)
                {
                a = emit(String.withCString("And"), ct, IROperand.useVal(emit(String.withCString("ZExt"), ct, IROperand.useVal(a), (IROperand*)0, (IROperand*)0)), IROperand.immI(wmask, ct), (IROperand*)0);
                b = emit(String.withCString("And"), ct, IROperand.useVal(emit(String.withCString("ZExt"), ct, IROperand.useVal(b), (IROperand*)0, (IROperand*)0)), IROperand.immI(wmask, ct), (IROperand*)0);
                sv = emit(String.withCString("And"), ct, IROperand.useVal(emit(String.withCString("ZExt"), ct, IROperand.useVal(sv), (IROperand*)0, (IROperand*)0)), IROperand.immI(wmask, ct), (IROperand*)0);
                }
            IRValue* sm = emit(String.withCString("And"), ct, IROperand.useVal(sv), IROperand.immI(w - (i64)1, ct), (IROperand*)0);
            IRValue* wc = emit(String.withCString("Const"), ct, IROperand.immI(w, ct), (IROperand*)0, (IROperand*)0);
            IRValue* inv = emit(String.withCString("Sub"), ct, IROperand.useVal(wc), IROperand.useVal(sm), (IROperand*)0);
            IRValue* invm = emit(String.withCString("And"), ct, IROperand.useVal(inv), IROperand.immI(w - (i64)1, ct), (IROperand*)0);
            IRValue* hi = emit(String.withCString("Shl"), ct, IROperand.useVal(a), IROperand.useVal(fshl ? sm : invm), (IROperand*)0);
            IRValue* lo = emit(String.withCString("LShr"), ct, IROperand.useVal(b), IROperand.useVal(fshl ? invm : sm), (IROperand*)0);
            IRValue* both = emit(String.withCString("Or"), ct, IROperand.useVal(hi), IROperand.useVal(lo), (IROperand*)0);
            IRInsn* z = IRInsn.with(String.withCString("ICmp"));
            IRValue* zv = new IRValue(String.withCString("Bool"));
            z.setRes(zv);
            z.setPred(String.withCString("EQ"));
            z.add(IROperand.useVal(sm));
            z.add(IROperand.useVal(emit(String.withCString("Const"), ct, IROperand.immI((i64)0, ct), (IROperand*)0, (IROperand*)0)));
            _blk.add(z);
            if (w < (i64)32)
                {
                IRValue* wide = emit(String.withCString("Select"), ct, IROperand.useVal(zv), IROperand.useVal(fshl ? a : b), IROperand.useVal(both));
                define(res, String.withCString("Trunc"), rt, IROperand.useVal(wide), (IROperand*)0, (IROperand*)0, (String*)0);
                }
            else
                define(res, String.withCString("Select"), rt, IROperand.useVal(zv), IROperand.useVal(fshl ? a : b),
                       IROperand.useVal(both), (String*)0);
            return;
            }
        if (callee.hasPrefix(String.withCString("@llvm.")))
            {
            // Markers that mean nothing to xc.
            if (callee.hasPrefix(String.withCString("@llvm.lifetime.")) || callee.hasPrefix(String.withCString("@llvm.dbg."))
                || callee.hasPrefix(String.withCString("@llvm.assume"))
                || callee.equals(String.withCString("@llvm.experimental.noalias.scope.decl")))
                return;
            // The maths: the C library's functions of the same meaning
            // (llvm.minnum is fmin, llvm.round C's round), the float forms
            // with their `f`.
            String* lib = (String*)0;
            String* fam = (String*)0;
            bool f32 = false;
            String* names[13];
            names[0] = String.withCString("sqrt"); names[1] = String.withCString("fabs"); names[2] = String.withCString("floor");
            names[3] = String.withCString("ceil"); names[4] = String.withCString("trunc"); names[5] = String.withCString("round");
            names[6] = String.withCString("rint"); names[7] = String.withCString("nearbyint"); names[8] = String.withCString("minnum");
            names[9] = String.withCString("maxnum"); names[10] = String.withCString("copysign"); names[11] = String.withCString("fma");
            names[12] = String.withCString("pow");
            for (u32 q = (u32)0; q < (u32)13 && fam == (String*)0; q = q + (u32)1)
                {
                String* p64 = String.withFormat("@llvm.%s.f64", names[q].cString());
                String* p32 = String.withFormat("@llvm.%s.f32", names[q].cString());
                if (callee.equals(p64))
                    fam = names[q];
                else if (callee.equals(p32))
                    {
                    fam = names[q];
                    f32 = true;
                    }
                }
            if (fam != (String*)0)
                {
                String* base = fam.equals(String.withCString("minnum")) ? String.withCString("fmin")
                             : fam.equals(String.withCString("maxnum")) ? String.withCString("fmax") : fam;
                lib = f32 ? base.appending(String.withCString("f")) : base;
                }
            // llvm.objectsize (a fortified C library call's bound): "not
            // known", which it may always answer: -1 when asked for the most
            // (its second operand `i1 false`), 0 for the least.
            if (callee.hasPrefix(String.withCString("@llvm.objectsize.i")) && args.count() >= (u32)2)
                {
                String* call = _s.substringFromByte(_s.byteIndexOf(callee));
                u32 c1 = call.byteIndexOf(String.withCString(", "));
                bool least = c1 != String.notFound() && call.substringFromByte(c1 + (u32)2).hasPrefix(String.withCString("i1 true"));
                define(res, String.withCString("Const"), rt, IROperand.immI(least ? (i64)0 : (i64)-1, rt), (IROperand*)0, (IROperand*)0, (String*)0);
                return;
                }
            // memset, memcpy and memmove: the C library's, without the last
            // operand (`isvolatile`, i1 false), memset's byte as the int it
            // takes; each returns its first operand, which LLVM's form drops.
            bool mset = callee.hasPrefix(String.withCString("@llvm.memset.p0.i"));
            bool mcpy = callee.hasPrefix(String.withCString("@llvm.memcpy.p0.p0.i"));
            bool mmov = callee.hasPrefix(String.withCString("@llvm.memmove.p0.p0.i"));
            bool memFn = (mset || mcpy || mmov) && args.count() == (u32)4 && rt.equals(String.withCString("Void"));
            if (memFn)
                {
                lib = String.withCString(mset ? "memset" : mcpy ? "memcpy" : "memmove");
                args.removeLast();
                zxArg.removeLast();
                if (mset && !((IRValue*)args.get((u32)1)).ty().equals(String.withCString("I32")))
                    args.set((u32)1, (Object*)emit(String.withCString("ZExt"), String.withCString("I32"),
                                                   IROperand.useVal((IRValue*)args.get((u32)1)), (IROperand*)0, (IROperand*)0));
                // xc's library declares it with a 64-bit size (wasm32's
                // size_t is 32): the size widened to the declaration's.
                IRSymbol* have = _m.symNamed(lib);
                if (have != (IRSymbol*)0 && have.signature() != (String*)0
                    && (have.signature().contains(String.withCString(", U64) ->"))
                        || have.signature().contains(String.withCString(", I64) ->")))
                    && ((IRValue*)args.get((u32)2)).ty().equals(String.withCString("I32")))
                    args.set((u32)2, (Object*)emit(String.withCString("ZExt"), String.withCString("U64"),
                                                   IROperand.useVal((IRValue*)args.get((u32)2)), (IROperand*)0, (IROperand*)0));
                }
            if (lib == (String*)0)
                {
                fail(String.withFormat("an intrinsic not read: %s", callee.cString()).cString());
                return;
                }
            String* n = String.withFormat("@%s", lib.cString());
            if (_globals.get((Hashable*)n) == (Object*)0)
                {
                _globals.set((Hashable*)n, (Object*)lib);
                String* sig = (String*)0;
                if (memFn)
                    {
                    IRValue* a0 = (IRValue*)args.get((u32)0);
                    sig = String.withFormat("(%s, %s, %s) -> %s", a0.ty().cString(), ((IRValue*)args.get((u32)1)).ty().cString(),
                                            ((IRValue*)args.get((u32)2)).ty().cString(), a0.ty().cString());
                    }
                else
                    {
                    String* ps = String.withString(rt);
                    for (u32 q = (u32)1; q < args.count(); q = q + (u32)1)
                        ps.appendFormat(", %s", rt.cString());
                    sig = String.withFormat("(%s) -> %s", ps.cString(), rt.cString());
                    }
                // xc's library may declare it already (memcpy): one symbol
                // of a name, or the IR's text (which has it once) no longer
                // matches the module.
                if (!hasSym(lib))
                    _m.addSym(IRSymbol.func(lib, sig, false, true));
                }
            callee = n;
            }
        IRInsn* c = (IRInsn*)0;
        if (fptr != (IRValue*)0)
            {
            c = IRInsn.with(String.withCString("CallIndirect"));
            c.setCc(String.withCString(sretCall ? "CallConv::Sret" : "CallConv::Standard"));
            c.add(IROperand.useVal(fptr));
            }
        else
            {
            String* sym = (String*)_globals.get((Hashable*)callee);
            if (sym == (String*)0)
                {
                fail("a call to a function not declared");
                return;
                }
            c = IRInsn.with(String.withCString("Call"));
            // CallConv::Sret: the first operand is the hidden result pointer.
            c.setCc(String.withCString(sretCall ? "CallConv::Sret" : "CallConv::Standard"));
            c.add(IROperand.sym(sym));
            IRSymbol* cs = byvalMarks.count() > (u32)0 ? _m.symNamed(sym) : (IRSymbol*)0;
            for (u32 q = (u32)0; cs != (IRSymbol*)0 && q < byvalMarks.count(); q = q + (u32)1)
                cs.setAttr((String*)byvalMarks.get(q), true);
            }
        // Through a pointer, a half past the eighth FP argument would need the
        // callee's marks to be placed (Darwin packs it in two bytes): clang's.
        if (fptr != (IRValue*)0 && anyHalf)
            {
            u32 fps = (u32)0;
            for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
                if (((IRValue*)args.get(i)).ty().hasPrefix(String.withCString("F")) || LlvmReader.isHalfTy((String*)argLl.get(i)))
                    fps = fps + (u32)1;
            if (fps > (u32)8)
                {
                fail("an indirect call passing a half on the stack");
                return;
                }
            }
        // A zeroext narrow argument goes as the unsigned type, as the callee
        // (clang's code too) reads the whole register. A half goes as C's carrier.
        for (u32 i = (u32)0; i < args.count(); i = i + (u32)1)
            {
            IRValue* a = (IRValue*)args.get(i);
            if (((Number*)zxArg.get(i)).asU32() == (u32)1)
                a = toUnsigned(a);
            if (LlvmReader.isHalfTy((String*)argLl.get(i)))
                a = halfToCarrier(a);
            c.add(IROperand.useVal(a));
            }
        c.add(IROperand.useVal(_mem));
        // A half result arrives as C's carrier.
        if (LlvmReader.isHalfTy(rlt))
            {
            IRValue* cr = new IRValue(String.withCString("F32"));
            c.setRes(cr);
            IRValue* hmo = new IRValue(String.withCString("Mem"));
            c.setMemRes(hmo);
            _blk.add(c);
            _mem = hmo;
            halfFromCarrier(cr, res);
            return;
            }
        // A zeroext narrow result arrives as the unsigned type: read it so,
        // then narrow it to the signed type the reader works in.
        String* ut = zx ? unsignedOf(rt) : rt;
        bool narrowBack = !ut.equals(rt);
        IRValue* wide = (IRValue*)0;
        if (pairRt != (String*)0)
            {
            IRValue* pr = new IRValue(pairRt);
            c.setRes(pr);
            IRValue* pmo = new IRValue(String.withCString("Mem"));
            c.setMemRes(pmo);
            _blk.add(c);
            _mem = pmo;
            Array* pts = pairParts(pairRt);
            Array* parts = new Array();
            for (u32 k = (u32)0; k < (u32)2; k = k + (u32)1)
                parts.add((Object*)emit(String.withCString("AggExtract"), (String*)pts.get(k), IROperand.useVal(pr),
                                        IROperand.immI((i64)k, String.withCString("I32")), (IROperand*)0));
            aggDefined(res, parts);
            return;
            }
        if (!rt.equals(String.withCString("Void")))
            {
            if (narrowBack)
                wide = new IRValue(ut);
            else
                {
                IRValue* r = res != (String*)0 ? valNamed(res, rt) : new IRValue(rt);
                r.setTy(rt);
                c.setRes(r);
                }
            if (wide != (IRValue*)0)
                c.setRes(wide);
            }
        IRValue* mo = new IRValue(String.withCString("Mem"));
        c.setMemRes(mo);
        _blk.add(c);
        _mem = mo;
        if (wide != (IRValue*)0)
            {
            IRValue* w32 = emit(String.withCString("ZExt"), String.withCString("I32"), IROperand.useVal(wide), (IROperand*)0, (IROperand*)0);
            define(res, String.withCString("Trunc"), rt, IROperand.useVal(w32), (IROperand*)0, (IROperand*)0, (String*)0);
            }
        }
    }
