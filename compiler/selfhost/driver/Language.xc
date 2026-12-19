// Language.xc — the language table: a source file's extension names a row.
// =========================================================================
//
// A language other than xc reaches xcc as LLVM IR. Its row says which
// command writes that IR, with which flags, what the program's link needs
// (the language's runtime libraries) and which functions xcc takes from the
// IR (the rest stay with the IR's compiler, linked as one object). C and C++
// are built in. More rows come from the file $XC_LANGUAGES names, one per
// line:
//
//     name | .ext .ext | command | IR flags | libraries | reads | linker | passes | read flags | frames
//
// `libraries` are `os:name` words (`macos:c++`): on macOS a name is the SDK's
// usr/lib/lib<name>.tbd, elsewhere `-l<name>`. `reads` is `all` (every
// function the reader can read) or `loops` (only functions with a loop that
// are not ODR copies and that no exception can pass through; see
// Languages.loopFunctions). A row in the file
// replaces a built-in one of the same name, and takes over its extensions.
// `linker`, when given, links the program on macOS (C++: clang++, for its
// runtime, unwind tables and exception tables, which the in-house link does
// not carry); empty, xcc links it. `passes`, when given, are clang's flags
// for a second step over the IR before xcc reads it (C++: -O1, which inlines
// the standard library's small functions into the loops and hoists what does
// not change in them); the functions xcc may take are marked noinline first,
// so their loops are not inlined into callers xcc leaves to clang.
// `read flags`, when given, make a second build of the source, with these
// flags added, the one xcc reads; clang's half is still the first build. A
// function is taken from the second only where the first has it and
// everything it names (C++: libc++'s parallel algorithms as plain loops,
// -D_LIBCPP_PSTL_BACKEND_SERIAL, while what xcc does not take keeps the
// library's own parallel backend). `frames` is `eh_frame` for a language
// whose unwinder reads clang's unwind tables (C++'s exceptions): xcc's link
// keeps them (ELF: .eh_frame, registered at start-up; Mach-O: __unwind_info,
// built from clang's __compact_unwind).
// `#` starts a comment line.

#import "Foundation.xc"
#import "Files.xc"
#import "Stdio.xc"
#import <LlvmRead>

// The table, read once (Languages.rows).
Array* gLanguageRows;
// Building a whole program (not -c): an ODR copy (`linkonce_odr`, a member
// function defined in its class, a template) xcc takes is then the
// program's one definition, so it may take one.
bool gLangWholeProgram;

class LanguageRow
    {
    String* _name;      // c, c++
    Array* _exts;       // of String*: ".c"
    String* _command;   // writes the LLVM IR: clang, clang++
    String* _irFlags;   // its flags for IR before LLVM's own passes
    Array* _libs;       // of String*: os:name, the link's runtime libraries
    bool _loopsOnly;    // reads `loops`: xcc takes only the functions with a loop
    String* _linker;    // links the program on macOS, or "": xcc's own link
    String* _passes;    // clang's flags for a second step over the IR, or ""
    String* _readFlags; // flags of a second build, the one xcc reads, or ""
    bool _ehFrames;     // frames `eh_frame`: the link keeps clang's unwind tables

    String* name(void)    { return _name; }
    Array* exts(void)     { return _exts; }
    String* command(void) { return _command; }
    String* irFlags(void) { return _irFlags; }
    Array* libs(void)     { return _libs; }
    bool loopsOnly(void)  { return _loopsOnly; }
    String* linker(void)  { return _linker; }
    String* passes(void)  { return _passes; }
    String* readFlags(void) { return _readFlags; }
    bool ehFrames(void)   { return _ehFrames; }

    static LanguageRow* make(String* name, String* exts, String* command, String* irFlags, String* libs, String* reads, String* linker, String* passes, String* readFlags, String* frames)
        {
        LanguageRow* r = new LanguageRow();
        r._name = name;
        r._exts = Languages.words(exts);
        r._command = command;
        r._irFlags = irFlags;
        r._libs = Languages.words(libs);
        r._loopsOnly = reads.equals(String.withCString("loops"));
        r._linker = linker;
        r._passes = passes;
        r._readFlags = readFlags;
        r._ehFrames = frames.equals(String.withCString("eh_frame"));
        return r;
        }

    bool takes(String* path)
        {
        for (u32 i = 0; i < _exts.count(); i = i + 1)
            if (path.hasSuffix((String*)_exts.get(i)))
                return true;
        return false;
        }

    // The libraries the link needs on `os` (macos, linux, windows).
    Array* libsFor(String* os)
        {
        Array* out = new Array();
        for (u32 i = 0; i < _libs.count(); i = i + 1)
            {
            String* w = (String*)_libs.get(i);
            u32 colon = w.indexOfByte((u8)':');
            if (colon != String.notFound() && w.substringBytes(0, colon).equals(os))
                out.add((Object*)w.substringFromByte(colon + 1));
            }
        return out;
        }
    }

// A pointer the header of a loop steps (Languages.pointerLoops).
class PtrIv
    {
    String* _name;      // %p
    String* _start;     // its value on entry
    String* _pre;       // the block it enters from
    String* _latch;     // the block it steps from
    i64 _step;          // bytes a step
    u32 _stepLine;      // the line of its step
    u32 _line;          // the line of its phi
    String* _elem;      // the type loaded and stored through it (a packed struct for a struct's fields)
    Array* _fieldLines; // Number@: for a struct, the lines of its field addresses (getelementptr i8, ptr p, i64 C)
    Array* _fieldIdx;   // Number@: the struct field each of them is
    i64 _field0;        // the field at offset 0 read through p itself, else -1

    String* name(void)   { return _name; }
    String* start(void)  { return _start; }
    String* pre(void)    { return _pre; }
    String* latch(void)  { return _latch; }
    i64 step(void)       { return _step; }
    u32 stepLine(void)   { return _stepLine; }
    u32 line(void)       { return _line; }
    String* elem(void)   { return _elem; }
    }

// What Languages.fmaCopies gathers as it splits clang's functions (#969).
class FmaState
    {
    Map* _groups;       // "#N" -> an attribute group's contents
    Map* _fmaGroup;     // "#N" -> "#K", its twin with AVX2 and FMA
    u32 _nextGroup;     // the next free group number
    String* _added;     // the twins' groups and the slots
    String* _table;     // the selector's rows: slot, base, avx2, avx512

    void init(void)
        {
        _fmaGroup = new Map();
        _added = new String();
        _table = new String();
        }
    }

// The characters of an LLVM value's name after its `%`.
class LlvmName
    {
    u8 _unused;
    static bool isNameByte(u8 c)
        {
        return (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9')
            || c == (u8)'_' || c == (u8)'.' || c == (u8)'$' || c == (u8)'-';
        }
    }

// The reader takes exception handlers (LlvmReader.setReadHandlers): a
// function with one is read, not left to clang.
bool gLangReadHandlers;

class Languages
    {
    u8 _unused;

    // The built-in rows. Both read clang's IR before LLVM's passes, the shape
    // xc's own lowering hands the optimiser. -funroll-loops: at -O1 clang
    // tags every loop llvm.loop.unroll.disable, which kept clang's half (the
    // functions xcc leaves to clang, compiled at -O2 from this IR) from
    // unrolling and interleaving; xcc's reader ignores loop metadata.
    static Array* builtIn(void)
        {
        Array* t = new Array();
        String* ir = String.withCString("-O1 -funroll-loops -Xclang -disable-llvm-passes -fno-discard-value-names -gline-tables-only -S -emit-llvm");
        t.add((Object*)LanguageRow.make(String.withCString("c"), String.withCString(".c"), String.withCString("clang"),
                                        ir, String.withCString(""), String.withCString("all"), String.withCString(""), String.withCString(""), String.withCString(""),
                                        String.withCString("")));
        // C++: libc++'s parallel algorithms (std::execution) are its
        // experimental library on macOS (libc++experimental.a), linked by
        // xcc like any system library. On win64 the mingw root's libc++.a
        // holds libc++abi and libunwind too (each also has its own archive:
        // naming those as well would link the unwinder twice). Its passes' -fno-unroll-loops keeps
        // the IR xcc reads unrolled. -replexitval=never: indvars would replace
        // an inner loop's exit value by its closed form (an escape-time loop's
        // count becomes the constant on one exit), a shape the outer-loop
        // vectoriser does not take; C's IR, read before any pass, keeps the phi.
        t.add((Object*)LanguageRow.make(String.withCString("c++"), String.withCString(".cpp .cc .cxx .C"), String.withCString("clang++"),
                                        ir.appending(String.withCString(" -fexperimental-library")),
                                        String.withCString("macos:c++ macos:c++experimental linux::libstdc++.so.6 linux::libgcc_s.so.1 windows:c++"),
                                        String.withCString("loops"), String.withCString(""),
                                        String.withCString("-O1 -fno-unroll-loops -fno-vectorize -fno-slp-vectorize -fno-discard-value-names -mllvm -rotation-max-header-size=0 -mllvm -indvars-widen-indvars=false -mllvm -replexitval=never"),
                                        String.withCString("-D_LIBCPP_PSTL_BACKEND_SERIAL"), String.withCString("eh_frame")));
        return t;
        }

    // The table: the file's rows first, then the built-in rows it does not
    // replace.
    static Array* rows(void)
        {
        if (gLanguageRows != (Array*)0)
            return gLanguageRows;
        Array* t = new Array();
        String* path = Platform.env(String.withCString("XC_LANGUAGES"));
        if (path.byteLength() > 0)
            {
            String* text = Files.readText(path);
            if (text == (String*)0)
                Stdio.error(String.withFormat("xcc: warning: XC_LANGUAGES: cannot read '%s'\n", path.cString()));
            else
                Languages.parse(text, t);
            }
        Array* b = Languages.builtIn();
        for (u32 i = 0; i < b.count(); i = i + 1)
            {
            LanguageRow* r = (LanguageRow*)b.get(i);
            bool replaced = false;
            for (u32 k = 0; k < t.count() && !replaced; k = k + 1)
                replaced = ((LanguageRow*)t.get(k)).name().equals(r.name());
            if (!replaced)
                t.add((Object*)r);
            }
        gLanguageRows = t;
        return t;
        }

    // Rows of the file's form added to t; a line that is not one is reported.
    static void parse(String* text, Array* t)
        {
        Array* lines = text.replacing(String.withCString("\r\n"), String.withCString("\n")).splitOnByte((u8)10);
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = ((String*)lines.get(i)).trimmed();
            if (l.byteLength() == 0 || l.hasPrefix(String.withCString("#")))
                continue;
            Array* f = l.splitOnByte((u8)'|');
            if (f.count() < 6 || f.count() > 10)
                {
                Stdio.error(String.withFormat("xcc: warning: XC_LANGUAGES line %u: want 6 to 10 fields separated by |, not %u\n",
                                              i + 1, f.count()));
                continue;
                }
            String* reads = ((String*)f.get(5)).trimmed();
            if (!reads.equals(String.withCString("all")) && !reads.equals(String.withCString("loops")))
                {
                Stdio.error(String.withFormat("xcc: warning: XC_LANGUAGES line %u: reads is all or loops, not '%s'\n",
                                              i + 1, reads.cString()));
                continue;
                }
            t.add((Object*)LanguageRow.make(((String*)f.get(0)).trimmed(), ((String*)f.get(1)).trimmed(),
                                            ((String*)f.get(2)).trimmed(), ((String*)f.get(3)).trimmed(),
                                            ((String*)f.get(4)).trimmed(), reads,
                                            f.count() >= 7 ? ((String*)f.get(6)).trimmed() : String.withCString(""),
                                            f.count() >= 8 ? ((String*)f.get(7)).trimmed() : String.withCString(""),
                                            f.count() >= 9 ? ((String*)f.get(8)).trimmed() : String.withCString(""),
                                            f.count() == 10 ? ((String*)f.get(9)).trimmed() : String.withCString("")));
            }
        }

    // The row for a source file, or 0 (xc, or not a language of the table).
    static LanguageRow* forFile(String* path)
        {
        if (path == (String*)0)
            return (LanguageRow*)0;
        Array* t = Languages.rows();
        for (u32 i = 0; i < t.count(); i = i + 1)
            if (((LanguageRow*)t.get(i)).takes(path))
                return (LanguageRow*)t.get(i);
        return (LanguageRow*)0;
        }

    // The space-separated words of s.
    static Array* words(String* s)
        {
        Array* out = new Array();
        u32 start = 0;
        for (u32 i = 0; i <= s.byteLength(); i = i + 1)
            {
            if (i == s.byteLength() || s.byteAt(i) == (u8)' ')
                {
                if (i > start)
                    out.add((Object*)s.substringBytes(start, i - start));
                start = i + 1;
                }
            }
        return out;
        }

    // ── reads `loops` ────────────────────────────────────────────────────
    //
    // The IR the reader is given: each function without a loop, each ODR
    // copy (linkonce, weak, available_externally: another object may define
    // it too, and xcc's objects have no weak definitions) and each function
    // with an exception handler (an invoke, a landing pad: xcc reads none)
    // becomes a declaration, so it stays with the IR's compiler. One that
    // only lets an exception pass through is xcc's: its unwind tables say
    // how to leave its frame. Only a function
    // with a loop can gain a par block; the rest of a C++ program
    // (constructors, the standard library's templates, exception paths)
    // never reaches xcc.
    static void setReadHandlers(bool b)
        {
        gLangReadHandlers = b;
        }

    static String* loopFunctions(String* text)
        {
        Array* lines = text.splitOnByte((u8)10);
        Map* nounwind = Languages.nounwindNames(lines);
        Array* structs = new Array();   // String@: the packed structs pointerLoops named, %xcst.<index>
        String* out = new String();
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define ")))
                {
                out.append(l);
                out.appendCString("\n");
                i = i + 1;
                continue;
                }
            u32 end = i + 1;
            while (end < lines.count() && !((String*)lines.get(end)).equals(String.withCString("}")))
                end = end + 1;
            String* fname = Languages.calleeOf(l, 0);
            if (!Languages.notOurs(l) && (fname == (String*)0 || !Languages.isStd(fname)) && Languages.hasLoop(lines, i + 1, end)
                && (gLangReadHandlers || !Languages.hasHandler(lines, i + 1, end)))
                {
                Languages.plainLabels(lines, i + 1, end);
                Languages.reroll(lines, i + 1, end);
                Languages.elementOffsets(lines, i + 1, end, String.withCString("xeo"));
                Languages.byteCounts(lines, i + 1, end);
                Languages.counted(lines, i + 1, end);
                Languages.pointerLoops(lines, i + 1, end, structs, Languages.hasHandler(lines, i + 1, end));
                // Again after it: an element read beside a pointer it made one
                // (a reverse iterator's `*(p - 1)`).
                Languages.elementOffsets(lines, i + 1, end, String.withCString("xeb"));
                Languages.downCounts(lines, i + 1, end);
                for (u32 k = i; k <= end && k < lines.count(); k = k + 1)
                    {
                    out.append((String*)lines.get(k));
                    out.appendCString("\n");
                    }
                }
            else
                {
                String* d = Languages.declarationOf(l);
                if (d != (String*)0)
                    {
                    out.append(d);
                    out.appendCString("\n");
                    }
                }
            i = end + 1;
            }
        // Before any use: the reader sizes a named type where it meets it.
        String* defs = new String();
        for (u32 k = 0; k < structs.count(); k = k + 1)
            defs.appendFormat("%%xcst.%u = type %s\n", k, ((String*)structs.get(k)).cString());
        defs.append(out);
        return defs;
        }

    // ── Loop extraction ─────────────────────────────────────────────────
    // A function xcc leaves to clang (one with an exception handler: main
    // with its vectors' destructors on the unwind path) keeps its loops out of
    // xcc's reach. Each outermost loop of such a function whose own body xcc
    // could take (no invoke or landing pad, no alloca; a call that may throw
    // is fine, the exception passes through) is moved into a function of its own,
    //     define internal i32 @<f>$xcl<k>(<live-ins>, ptr <live-out slots>)
    // which xcc reads and lifts like any other; the loop's place in <f> is a
    // block that calls it, loads what the loop leaves for later (each
    // live-out, through a slot the caller allocates) and goes on to the exit
    // it returns the number of. Live-ins keep their names as parameters, so
    // the loop's lines move as they are. clang's build only (see CPath).
    static String* extractLoops(String* text)
        {
        Array* lines = text.splitOnByte((u8)10);
        // A numbered type (`%0 = type ...`) is named like a numbered value,
        // which the renaming below would take it for.
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() > 1 && l.byteAt(0) == (u8)'%' && l.byteAt(1) >= (u8)'0' && l.byteAt(1) <= (u8)'9'
                && l.contains(String.withCString(" = type ")))
                return text;
            }
        Map* nounwind = Languages.nounwindNames(lines);
        String* out = new String();
        String* added = new String();
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define ")))
                {
                out.append(l);
                out.appendCString("\n");
                i = i + 1;
                continue;
                }
            u32 end = i + 1;
            while (end < lines.count() && !((String*)lines.get(end)).equals(String.withCString("}")))
                end = end + 1;
            String* fname = Languages.calleeOf(l, 0);
            Array* fn = new Array();
            for (u32 k = i; k <= end && k < lines.count(); k = k + 1)
                fn.add(lines.get(k));
            if (fname != (String*)0 && !fname.hasPrefix(String.withCString("@\"")) && !Languages.notOurs(l) && !Languages.isStd(fname)
                && end < lines.count() && Languages.hasLoop(lines, i + 1, end) && Languages.hasHandler(lines, i + 1, end))
                {
                Array* named = Languages.numberedNamed(fn);
                if (named != (Array*)0)
                    {
                    Map* tried = new Map();
                    u32 k = 0;
                    Array* next = Languages.extractOne(named, fname, k, nounwind, tried, added);
                    while (next != (Array*)0 && k < 64)
                        {
                        named = next;
                        k = k + 1;
                        next = Languages.extractOne(named, fname, k, nounwind, tried, added);
                        }
                    if (k > 0)
                        fn = named;
                    }
                }
            for (u32 k = 0; k < fn.count(); k = k + 1)
                {
                out.append((String*)fn.get(k));
                out.appendCString("\n");
                }
            i = end + 1;
            }
        out.append(added);
        return out;
        }

    // The functions extractLoops made (`@<f>$xcl<k>`), from its text.
    static String* extractedOnly(String* text)
        {
        Array* lines = text.splitOnByte((u8)10);
        String* out = new String();
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define internal i32 @")) || !l.contains(String.withCString("$xcl")))
                {
                i = i + 1;
                continue;
                }
            while (i < lines.count())
                {
                out.append((String*)lines.get(i));
                out.appendCString("\n");
                if (((String*)lines.get(i)).equals(String.withCString("}")))
                    break;
                i = i + 1;
                }
            i = i + 1;
            }
        return out;
        }

    // The read build with the extracted functions of clang's build added,
    // and a declaration of each function they call that it lacks: xcc reads
    // them from there (takeFrom keeps them, clang's build having them).
    static String* withExtracted(String* readBuild, String* extracted, String* clangText)
        {
        if (extracted.byteLength() == 0)
            return readBuild;
        Map* rfuncs = new Map();
        Map* rglobs = new Map();
        Languages.symbolsOf(readBuild, rfuncs, rglobs);
        Map* cfuncs = new Map();
        Map* cglobs = new Map();
        Languages.symbolsOf(clangText, cfuncs, cglobs);
        String* out = String.withString(readBuild);
        Map* seen = new Map();
        Array* el = extracted.splitOnByte((u8)10);
        for (u32 i = 0; i < el.count(); i = i + 1)
            {
            String* l = (String*)el.get(i);
            u32 c = l.byteIndexOf(String.withCString(" call "));
            String* n = c != String.notFound() ? Languages.calleeOf(l, c) : (String*)0;
            if (n == (String*)0 || rfuncs.get((Hashable*)n) != (Object*)0 || seen.get((Hashable*)n) != (Object*)0)
                continue;
            String* d = (String*)cfuncs.get((Hashable*)n);
            if (d == (String*)0)
                continue;
            seen.set((Hashable*)n, (Object*)n);
            String* decl = d.hasPrefix(String.withCString("define ")) ? Languages.declarationOf(d) : d;
            if (decl != (String*)0)
                {
                out.append(decl);
                out.appendCString("\n");
                }
            }
        out.append(extracted);
        return out;
        }

    // clang's half with no debug locations in an extracted function it
    // compiles (one xcc did not read): its lines' scope is the function it
    // came from, which LLVM's verifier allows only there.
    static String* plainExtracted(String* restText)
        {
        Array* lines = restText.splitOnByte((u8)10);
        String* out = new String();
        bool inside = false;
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("define ")))
                inside = l.contains(String.withCString("$xcl"));
            else if (l.equals(String.withCString("}")))
                inside = false;
            else if (inside)
                l = Languages.withoutDbg(l);
            out.append(l);
            if (i + 1 < lines.count())
                out.appendCString("\n");
            }
        return out;
        }

    // ── clang's half at the program's one level (#969) ─────────────────
    // Under x86-64's runtime dispatch, xcc's half runs every function with a
    // multiply-add to fuse at the level the CPU has (its avx2 copies). A
    // function clang compiles (one xcc cannot read yet) gets the same: two
    // bodies, `<f>$base` as written and `<f>$avx2` built for AVX2 and FMA,
    // and `<f>` becomes a jump through a slot that a load-time constructor
    // fills by the runtime's own selector (_xt_simd_select4, the level xcc's
    // half took). So the whole program fuses on an FMA CPU and nothing does
    // on an older one, as clang's one rule per build. Functions without a
    // multiply-add stay single: the level changes no other result.
    static String* fmaCopies(String* text)
        {
        Array* lines = text.splitOnByte((u8)10);
        Map* groups = new Map();      // "#N" -> the group's contents
        u32 nextGroup = 0;
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("attributes #")))
                continue;
            u32 eq = l.byteIndexOf(String.withCString(" = { "));
            if (eq == String.notFound() || !l.hasSuffix(String.withCString(" }")))
                continue;
            String* id = l.substringBytes(11, eq - 11);
            groups.set((Hashable*)id, (Object*)l.substringBytes(eq + 5, l.byteLength() - eq - 7));
            u32 n = Languages.decimalOf(id.substringFromByte(1));
            if (n + 1 > nextGroup)
                nextGroup = n + 1;
            }
        FmaState* st = new FmaState();
        st._groups = groups;
        st._nextGroup = nextGroup;
        String* out = new String();
        u32 copies = 0;
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            u32 end = i;
            if (l.hasPrefix(String.withCString("define ")))
                {
                end = i + 1;
                while (end < lines.count() && !((String*)lines.get(end)).equals(String.withCString("}")))
                    end = end + 1;
                }
            String* done = end > i && end < lines.count() ? Languages.fmaSplit(lines, i, end, st) : (String*)0;
            if (done != (String*)0)
                {
                out.append(done);
                copies = copies + 1;
                }
            else
                for (u32 k = i; k <= end && k < lines.count(); k = k + 1)
                    {
                    out.append((String*)lines.get(k));
                    if (k + 1 < lines.count())
                        out.appendCString("\n");
                    }
            i = end + 1;
            }
        if (copies == 0)
            return text;
        out.appendCString("\n");
        out.append(st._added);
        out.appendFormat("@__xc_fma_table = internal global [%u x ptr] [%s]\n", copies * 4, st._table.cString());
        out.appendCString("declare void @_xt_simd_select4(ptr, i32)\n");
        out.appendFormat("define internal void @__xc_fma_init() {\nxc.entry:\n"
                         "  call void @_xt_simd_select4(ptr @__xc_fma_table, i32 %u)\n  ret void\n}\n", copies);
        // The constructor runs first (priority 101), before C++'s own.
        String* entry = String.withCString("{ i32, ptr, ptr } { i32 101, ptr @__xc_fma_init, ptr null }");
        String* key = String.withCString("@llvm.global_ctors = appending global [");
        u32 at = out.byteIndexOf(key);
        if (at == String.notFound())
            {
            out.appendFormat("@llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [%s]\n", entry.cString());
            return out;
            }
        u32 nb = at + key.byteLength();
        u32 x = Languages.byteFrom(out, (u8)' ', nb);
        u32 n = Languages.decimalOf(out.substringBytes(nb, x - nb));
        u32 open = out.byteIndexOf(String.withCString("}] ["), x);
        String* r = out.substringBytes(0, nb);
        r.appendFormat("%u", n + 1);
        r.append(out.substringBytes(x, open + 4 - x));
        r.append(entry);
        r.appendCString(", ");
        r.append(out.substringFromByte(open + 4));
        return r;
        }

    static u32 decimalOf(String* s)
        {
        u32 n = 0;
        for (u32 i = 0; i < s.byteLength() && s.byteAt(i) >= (u8)'0' && s.byteAt(i) <= (u8)'9'; i = i + 1)
            n = n * 10 + (u32)(s.byteAt(i) - (u8)'0');
        return n;
        }

    // `@name` with a suffix: inside the quotes of a quoted name.
    static String* fmaName(String* raw, u8* sfx)
        {
        if (raw.byteLength() > 1 && raw.byteAt(0) == (u8)'"')
            return raw.substringBytes(0, raw.byteLength() - 1).appending(String.withCString(sfx)).appending(String.withCString("\""));
        return raw.appending(String.withCString(sfx));
        }

    // A define line's linkage, visibility or storage word, which an internal
    // copy drops.
    static bool fmaLinkageWord(String* t)
        {
        String* all = String.withCString(" private internal linkonce weak common appending extern_weak linkonce_odr"
                                         " weak_odr external default hidden protected dso_local dso_preemptable"
                                         " dllimport dllexport available_externally ");
        return all.contains(String.withFormat(" %s ", t.cString()));
        }

    // The three functions for the define at lines[d..e] (e its `}`), its
    // slot and table row added to st; 0 when it keeps one body (no
    // multiply-add, or a form the jump cannot pass on: varargs, a calling
    // convention named, a block address).
    static String* fmaSplit(Array* lines, u32 d, u32 e, FmaState* st)
        {
        bool worth = false;
        for (u32 i = d + 1; i < e; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.contains(String.withCString("blockaddress(")) || l.contains(String.withCString("musttail "))
                || l.contains(String.withCString("@llvm.localescape")) || l.contains(String.withCString("indirectbr ")))
                return (String*)0;
            if (l.contains(String.withCString("@llvm.fmuladd."))
                || ((l.contains(String.withCString("= fadd ")) || l.contains(String.withCString("= fsub ")))
                    && (l.contains(String.withCString(" contract ")) || l.contains(String.withCString(" fast ")))))
                worth = true;
            }
        if (!worth)
            return (String*)0;
        String* def = (String*)lines.get(d);
        if (!def.hasSuffix(String.withCString(" {")) || def.contains(String.withCString("...)"))
            || def.contains(String.withCString(" prefix ")) || def.contains(String.withCString(" prologue ")))
            return (String*)0;
        u32 at = def.byteIndexOf(String.withCString(" @"));
        if (at == String.notFound())
            return (String*)0;
        u32 open = String.notFound();
        if (def.byteAt(at + 2) == (u8)'"')
            {
            u32 q = Languages.byteFrom(def, (u8)'"', at + 3);
            open = q != String.notFound() ? q + 1 : String.notFound();
            }
        else
            open = Languages.byteFrom(def, (u8)'(', at);
        if (open == String.notFound() || open >= def.byteLength() || def.byteAt(open) != (u8)'(')
            return (String*)0;
        u32 depth = 0;
        u32 close = String.notFound();
        for (u32 i = open; i < def.byteLength() && close == String.notFound(); i = i + 1)
            {
            u8 c = def.byteAt(i);
            if (c == (u8)'(')
                depth = depth + 1;
            else if (c == (u8)')')
                {
                depth = depth - 1;
                if (depth == 0)
                    close = i;
                }
            }
        if (close == String.notFound())
            return (String*)0;
        String* raw = def.substringBytes(at + 2, open - at - 2);
        String* params = def.substringBytes(open + 1, close - open - 1);
        String* prefix = def.substringBytes(0, at);           // "define ... <ret type>"
        String* tail = def.substringBytes(close + 1, def.byteLength() - close - 3);
        // The return type: the prefix's last word, or its last bracketed one.
        u32 rs = prefix.byteLength();
        u8 last = prefix.byteAt(rs - 1);
        if (last == (u8)'}' || last == (u8)']' || last == (u8)'>')
            {
            u32 nest = 0;
            bool found = false;
            while (rs > 0 && !found)
                {
                rs = rs - 1;
                u8 c = prefix.byteAt(rs);
                if (c == (u8)'}' || c == (u8)']' || c == (u8)'>')
                    nest = nest + 1;
                else if (c == (u8)'{' || c == (u8)'[' || c == (u8)'<')
                    {
                    nest = nest - 1;
                    found = nest == 0;
                    }
                }
            }
        else
            while (rs > 0 && prefix.byteAt(rs - 1) != (u8)' ')
                rs = rs - 1;
        String* ret = prefix.substringFromByte(rs);
        // The copies are internal: the prefix without its linkage, visibility
        // and storage words. A calling convention keeps the function single.
        Array* words = prefix.substringBytes(0, rs).splitOnByte((u8)' ');
        String* head = String.withCString("define internal");
        for (u32 w = 1; w < words.count(); w = w + 1)
            {
            String* t = (String*)words.get(w);
            if (t.byteLength() == 0)
                continue;
            if (t.hasSuffix(String.withCString("cc")) || t.equals(String.withCString("cc")))
                return (String*)0;
            if (!Languages.fmaLinkageWord(t))
                head.appendFormat(" %s", t.cString());
            }
        head.appendFormat(" %s", ret.cString());
        // The tails: the base keeps its group, personality and debug scope;
        // the twin takes the AVX2 + FMA group and no debug scope (LLVM allows
        // a scope in one function only); the jump keeps the comdat and group.
        Array* toks = tail.splitOnByte((u8)' ');
        String* baseTail = new String();
        String* twinTail = new String();
        String* jumpTail = new String();
        u32 t = 0;
        while (t < toks.count())
            {
            String* k = (String*)toks.get(t);
            if (k.byteLength() == 0)
                {
                t = t + 1;
                continue;
                }
            if (k.equals(String.withCString("personality")) && t + 2 < toks.count())
                {
                String* p = String.withFormat(" personality %s %s", ((String*)toks.get(t + 1)).cString(),
                                              ((String*)toks.get(t + 2)).cString());
                baseTail.append(p);
                twinTail.append(p);
                t = t + 3;
                continue;
                }
            if (k.equals(String.withCString("!dbg")) && t + 1 < toks.count())
                {
                baseTail.appendFormat(" !dbg %s", ((String*)toks.get(t + 1)).cString());
                t = t + 2;
                continue;
                }
            if (k.equals(String.withCString("comdat")) || k.hasPrefix(String.withCString("comdat(")))
                {
                jumpTail.appendFormat(" %s", k.cString());
                t = t + 1;
                continue;
                }
            if (k.hasPrefix(String.withCString("#")))
                {
                String* g = (String*)st._groups.get((Hashable*)k);
                if (g != (String*)0 && g.contains(String.withCString("naked")))
                    return (String*)0;
                String* twin = (String*)st._fmaGroup.get((Hashable*)k);
                if (twin == (String*)0)
                    {
                    twin = String.withFormat("#%u", st._nextGroup);
                    st._nextGroup = st._nextGroup + 1;
                    st._fmaGroup.set((Hashable*)k, (Object*)twin);
                    String* body = g != (String*)0 ? g : String.withCString("");
                    String* tf = String.withCString("\"target-features\"=\"");
                    u32 f = body.byteIndexOf(tf);
                    if (f != String.notFound())
                        body = body.substringBytes(0, f + tf.byteLength()).appending(String.withCString("+avx,+avx2,+fma,"))
                                   .appending(body.substringFromByte(f + tf.byteLength()));
                    else
                        body = body.appending(String.withCString(" \"target-features\"=\"+avx,+avx2,+fma\""));
                    st._added.appendFormat("attributes %s = { %s }\n", twin.cString(), body.cString());
                    }
                baseTail.appendFormat(" %s", k.cString());
                twinTail.appendFormat(" %s", twin.cString());
                jumpTail.appendFormat(" %s", k.cString());
                t = t + 1;
                continue;
                }
            baseTail.appendFormat(" %s", k.cString());
            twinTail.appendFormat(" %s", k.cString());
            jumpTail.appendFormat(" %s", k.cString());
            t = t + 1;
            }
        String* baseName = Languages.fmaName(raw, "$base");
        String* twinName = Languages.fmaName(raw, "$avx2");
        String* slot = Languages.fmaName(raw, "$slot");
        String* out = new String();
        out.appendFormat("%s @%s(%s)%s {\n", head.cString(), baseName.cString(), params.cString(), baseTail.cString());
        for (u32 i = d + 1; i < e; i = i + 1)
            {
            out.append((String*)lines.get(i));
            out.appendCString("\n");
            }
        out.appendCString("}\n");
        out.appendFormat("%s @%s(%s)%s {\n", head.cString(), twinName.cString(), params.cString(), twinTail.cString());
        for (u32 i = d + 1; i < e; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.trimmed().hasPrefix(String.withCString("#dbg_")) || l.contains(String.withCString("@llvm.dbg.")))
                continue;
            out.append(Languages.withoutMd(Languages.withoutDbg(l), " !llvm.loop !"));
            out.appendCString("\n");
            }
        out.appendCString("}\n");
        // The jump: the original's name and linkage, the slot's function.
        out.appendFormat("%s @%s(%s)%s {\nxc.entry:\n  %%xc.f = load ptr, ptr @%s\n",
                         prefix.cString(), raw.cString(), params.cString(), jumpTail.cString(), slot.cString());
        if (ret.equals(String.withCString("void")))
            out.appendFormat("  musttail call void %%xc.f(%s)\n  ret void\n}", params.cString());
        else
            out.appendFormat("  %%xc.r = musttail call %s %%xc.f(%s)\n  ret %s %%xc.r\n}",
                             ret.cString(), params.cString(), ret.cString());
        if (e + 1 < lines.count())
            out.appendCString("\n");
        st._added.appendFormat("@%s = internal global ptr @%s\n", slot.cString(), baseName.cString());
        st._table.appendFormat("%sptr @%s, ptr @%s, ptr @%s, ptr @%s", st._table.byteLength() == 0 ? "" : ", ",
                              slot.cString(), baseName.cString(), twinName.cString(), twinName.cString());
        return out;
        }

    // l without each `, <key><digits>` (a metadata attachment).
    static String* withoutMd(String* l, u8* k)
        {
        String* key = String.withCString(k);
        u32 p = l.byteIndexOf(key);
        while (p != String.notFound())
            {
            u32 e = p + key.byteLength();
            while (e < l.byteLength() && l.byteAt(e) >= (u8)'0' && l.byteAt(e) <= (u8)'9')
                e = e + 1;
            u32 b = p > 0 && l.byteAt(p - 1) == (u8)',' ? p - 1 : p;
            l = l.substringBytes(0, b).appending(l.substringFromByte(e));
            p = l.byteIndexOf(key);
            }
        return l;
        }

    // Whether l is a block's label line (`name:`, maybe with a comment).
    static bool isLabelLine(String* l)
        {
        if (l.byteLength() == 0)
            return false;
        u8 c = l.byteAt(0);
        if (c == (u8)' ' || c == (u8)';' || c == (u8)'}' || c == (u8)'\t' || l.hasPrefix(String.withCString("define ")))
            return false;
        return l.indexOfByte((u8)':') != String.notFound();
        }

    static String* labelOf(String* l)
        {
        return l.substringBytes(0, l.indexOfByte((u8)':'));
        }

    // fn (its define line, body and `}`) with every numbered name (`%7`,
    // block `7:`, the unlabelled entry block's implicit number) given a name
    // (`%xn7`): a function split in two leaves gaps in either half's
    // numbering, which LLVM's parser refuses. 0 where it cannot (inline
    // assembly, whose text may hold `%0`).
    static Array* numberedNamed(Array* fn)
        {
        String* d = (String*)fn.get(0);
        Array* out = new Array();
        out.addAll(fn);
        // The unnamed parameters are numbered first, then the entry block.
        if (fn.count() > 1 && !Languages.isLabelLine((String*)fn.get(1)))
            {
            u32 open = d.indexOfByte((u8)'(');
            u32 k = 0;
            Array* ps = open != String.notFound() ? Languages.namesIn(d.substringFromByte(open)) : new Array();
            for (u32 p = 0; p < ps.count(); p = p + 1)
                if (Languages.isNumberName((String*)ps.get(p)))
                    k = k + 1;
            out.insert(1, (Object*)String.withFormat("%u:", k));
            }
        Map* ren = new Map();
        bool hasAsm = false;
        for (u32 i = 0; i < out.count(); i = i + 1)
            {
            String* l = (String*)out.get(i);
            if (l.contains(String.withCString(" asm ")))
                hasAsm = true;
            Array* ns = Languages.namesIn(l);
            for (u32 k = 0; k < ns.count(); k = k + 1)
                {
                String* n = (String*)ns.get(k);
                if (Languages.isNumberName(n))
                    ren.set((Hashable*)n, (Object*)String.withFormat("%%xn%s", n.substringFromByte(1).cString()));
                }
            }
        if (ren.count() == 0)
            {
            // Only the entry's label, maybe: it is named too.
            for (u32 i = 1; i < out.count(); i = i + 1)
                {
                String* l = (String*)out.get(i);
                if (Languages.isLabelLine(l) && l.byteAt(0) >= (u8)'0' && l.byteAt(0) <= (u8)'9')
                    out.set(i, (Object*)String.withFormat("xn%s", l.cString()));
                }
            return out;
            }
        if (hasAsm)
            return (Array*)0;
        for (u32 i = 0; i < out.count(); i = i + 1)
            {
            String* l = Languages.renamed((String*)out.get(i), ren);
            if (i > 0 && Languages.isLabelLine(l) && l.byteAt(0) >= (u8)'0' && l.byteAt(0) <= (u8)'9')
                l = String.withFormat("xn%s", l.cString());
            out.set(i, (Object*)l);
            }
        return out;
        }

    static bool isNumberName(String* n)
        {
        if (n.byteLength() < 2 || n.byteAt(0) != (u8)'%')
            return false;
        for (u32 i = 1; i < n.byteLength(); i = i + 1)
            if (n.byteAt(i) < (u8)'0' || n.byteAt(i) > (u8)'9')
                return false;
        return true;
        }

    // One loop of fn (named, see numberedNamed) moved into @<fname>$xcl<k>,
    // whose text goes onto `added`: fn's new lines, or 0 where no loop is
    // left to move. A loop that cannot move is noted in `tried` (by its
    // header) and not looked at again.
    static Array* extractOne(Array* fn, String* fname, u32 k, Map* nounwind, Map* tried, String* added)
        {
        // The blocks: label, first line, end (exclusive).
        Array* bl = new Array();
        Array* bs = new Array();
        Array* be = new Array();
        Map* index = new Map();
        for (u32 i = 1; i + 1 < fn.count(); i = i + 1)
            {
            String* l = (String*)fn.get(i);
            if (!Languages.isLabelLine(l))
                continue;
            if (bl.count() > 0)
                be.add((Object*)Number.with(i));
            String* lab = Languages.labelOf(l);
            if (lab.hasPrefix(String.withCString("\"")))
                return (Array*)0;
            index.set((Hashable*)lab, (Object*)Number.with(bl.count()));
            bl.add((Object*)lab);
            bs.add((Object*)Number.with(i + 1));
            }
        if (bl.count() < 2)
            return (Array*)0;
        be.add((Object*)Number.with(fn.count() - 1));
        u32 nb = bl.count();
        // Successors: every `label %x` of a block.
        Array* succ = new Array();
        Array* pred = new Array();
        for (u32 b = 0; b < nb; b = b + 1)
            {
            succ.add((Object*)new Array());
            pred.add((Object*)new Array());
            }
        String* lk = String.withCString("label %");
        for (u32 b = 0; b < nb; b = b + 1)
            {
            for (u32 i = ((Number*)bs.get(b)).asU32(); i < ((Number*)be.get(b)).asU32(); i = i + 1)
                {
                String* l = (String*)fn.get(i);
                for (u32 p = l.byteIndexOf(lk); p != String.notFound(); p = l.byteIndexOf(lk, p + 1))
                    {
                    u32 s = p + 6;
                    u32 e = s + 1;
                    while (e < l.byteLength() && LlvmName.isNameByte(l.byteAt(e)))
                        e = e + 1;
                    Number* t = (Number*)index.get((Hashable*)l.substringBytes(s + 1, e - s - 1));
                    if (t == (Number*)0)
                        return (Array*)0;
                    Array* sb = (Array*)succ.get(b);
                    if (sb.indexOf((Object*)t) == (u32)$FFFFFFFF)
                        {
                        bool dup = false;
                        for (u32 q = 0; q < sb.count(); q = q + 1)
                            if (((Number*)sb.get(q)).asU32() == t.asU32())
                                dup = true;
                        if (!dup)
                            {
                            sb.add((Object*)t);
                            ((Array*)pred.get(t.asU32())).add((Object*)Number.with(b));
                            }
                        }
                    }
                }
            }
        // Reverse postorder from the entry, then dominators (Cooper, Harvey
        // and Kennedy's iteration).
        Array* rpoNum = new Array();
        for (u32 b = 0; b < nb; b = b + 1)
            rpoNum.add((Object*)Number.with((u32)$FFFFFFFF));
        Array* post = new Array();
        Array* stack = new Array();
        Array* next = new Array();
        Array* seenB = new Array();
        for (u32 b = 0; b < nb; b = b + 1)
            {
            next.add((Object*)Number.with(0));
            seenB.add((Object*)Number.with(0));
            }
        stack.add((Object*)Number.with(0));
        seenB.set(0, (Object*)Number.with(1));
        while (stack.count() > 0)
            {
            u32 b = ((Number*)stack.get(stack.count() - 1)).asU32();
            u32 n = ((Number*)next.get(b)).asU32();
            Array* sb = (Array*)succ.get(b);
            if (n < sb.count())
                {
                next.set(b, (Object*)Number.with(n + 1));
                u32 t = ((Number*)sb.get(n)).asU32();
                if (((Number*)seenB.get(t)).asU32() == 0)
                    {
                    seenB.set(t, (Object*)Number.with(1));
                    stack.add((Object*)Number.with(t));
                    }
                continue;
                }
            stack.removeLast();
            post.add((Object*)Number.with(b));
            }
        Array* rpo = new Array();
        for (u32 q = post.count(); q > 0; q = q - 1)
            {
            u32 b = ((Number*)post.get(q - 1)).asU32();
            rpoNum.set(b, (Object*)Number.with(rpo.count()));
            rpo.add((Object*)Number.with(b));
            }
        u32 none = (u32)$FFFFFFFF;
        Array* idom = new Array();
        for (u32 b = 0; b < nb; b = b + 1)
            idom.add((Object*)Number.with(none));
        idom.set(0, (Object*)Number.with(0));
        bool changed = true;
        while (changed)
            {
            changed = false;
            for (u32 q = 1; q < rpo.count(); q = q + 1)
                {
                u32 b = ((Number*)rpo.get(q)).asU32();
                u32 nd = none;
                Array* pb = (Array*)pred.get(b);
                for (u32 r = 0; r < pb.count(); r = r + 1)
                    {
                    u32 p = ((Number*)pb.get(r)).asU32();
                    if (((Number*)idom.get(p)).asU32() == none)
                        continue;
                    if (nd == none)
                        {
                        nd = p;
                        continue;
                        }
                    u32 f1 = p;
                    u32 f2 = nd;
                    while (f1 != f2)
                        {
                        while (((Number*)rpoNum.get(f1)).asU32() > ((Number*)rpoNum.get(f2)).asU32())
                            f1 = ((Number*)idom.get(f1)).asU32();
                        while (((Number*)rpoNum.get(f2)).asU32() > ((Number*)rpoNum.get(f1)).asU32())
                            f2 = ((Number*)idom.get(f2)).asU32();
                        }
                    nd = f1;
                    }
                if (nd != ((Number*)idom.get(b)).asU32())
                    {
                    idom.set(b, (Object*)Number.with(nd));
                    changed = true;
                    }
                }
            }
        // Natural loops: a back edge u -> h (h dominates u) and the blocks
        // that reach u without passing h. One loop per header.
        Array* heads = new Array();
        Array* bodies = new Array();
        for (u32 u = 0; u < nb; u = u + 1)
            {
            if (((Number*)idom.get(u)).asU32() == none)
                continue;
            Array* su = (Array*)succ.get(u);
            for (u32 q = 0; q < su.count(); q = q + 1)
                {
                u32 h = ((Number*)su.get(q)).asU32();
                if (!Languages.domIn(idom, h, u))
                    continue;
                u32 at = none;
                for (u32 r = 0; r < heads.count(); r = r + 1)
                    if (((Number*)heads.get(r)).asU32() == h)
                        at = r;
                Array* lp = (Array*)0;
                if (at == none)
                    {
                    lp = new Array();
                    for (u32 b = 0; b < nb; b = b + 1)
                        lp.add((Object*)Number.with(0));
                    lp.set(h, (Object*)Number.with(1));
                    heads.add((Object*)Number.with(h));
                    bodies.add((Object*)lp);
                    }
                else
                    lp = (Array*)bodies.get(at);
                Array* work = new Array();
                if (((Number*)lp.get(u)).asU32() == 0)
                    {
                    lp.set(u, (Object*)Number.with(1));
                    work.add((Object*)Number.with(u));
                    }
                while (work.count() > 0)
                    {
                    u32 w = ((Number*)work.get(work.count() - 1)).asU32();
                    work.removeLast();
                    Array* pw = (Array*)pred.get(w);
                    for (u32 r = 0; r < pw.count(); r = r + 1)
                        {
                        u32 p = ((Number*)pw.get(r)).asU32();
                        if (((Number*)lp.get(p)).asU32() == 0 && ((Number*)idom.get(p)).asU32() != none)
                            {
                            lp.set(p, (Object*)Number.with(1));
                            work.add((Object*)Number.with(p));
                            }
                        }
                    }
                }
            }
        // The largest loop not yet tried first: an outer loop before its inner ones.
        while (true)
            {
            u32 best = none;
            u32 bestSize = 0;
            for (u32 r = 0; r < heads.count(); r = r + 1)
                {
                String* hl = (String*)bl.get(((Number*)heads.get(r)).asU32());
                if (tried.get((Hashable*)hl) != (Object*)0)
                    continue;
                u32 size = 0;
                Array* lp = (Array*)bodies.get(r);
                for (u32 b = 0; b < nb; b = b + 1)
                    size = size + ((Number*)lp.get(b)).asU32();
                if (size > bestSize)
                    {
                    best = r;
                    bestSize = size;
                    }
                }
            if (best == none)
                return (Array*)0;
            u32 h = ((Number*)heads.get(best)).asU32();
            tried.set((Hashable*)bl.get(h), (Object*)bl.get(h));
            Array* res = Languages.moveLoop(fn, fname, k, nounwind, bl, bs, be, succ, pred, idom, h, (Array*)bodies.get(best), added);
            if (res != (Array*)0)
                return res;
            }
        return (Array*)0;
        }

    // Whether block a dominates block b (idom: each block's immediate dominator).
    static bool domIn(Array* idom, u32 a, u32 b)
        {
        u32 x = b;
        for (u32 guard = 0; guard < 100000; guard = guard + 1)
            {
            if (x == a)
                return true;
            u32 p = ((Number*)idom.get(x)).asU32();
            if (p == x || p == (u32)$FFFFFFFF)
                return false;
            x = p;
            }
        return false;
        }

    // The loop of header h (in: 1 per block in it) moved out of fn, or 0
    // where it cannot be.
    static Array* moveLoop(Array* fn, String* fname, u32 k, Map* nounwind, Array* bl, Array* bs, Array* be,
                           Array* succ, Array* pred, Array* idom, u32 h, Array* lp, String* added)
        {
        u32 nb = bl.count();
        if (h == 0)
            return (Array*)0;
        // One way in: from one block outside (the preheader).
        u32 pre = (u32)$FFFFFFFF;
        Array* ph = (Array*)pred.get(h);
        for (u32 r = 0; r < ph.count(); r = r + 1)
            {
            u32 p = ((Number*)ph.get(r)).asU32();
            if (((Number*)lp.get(p)).asU32() != 0)
                continue;
            if (pre != (u32)$FFFFFFFF)
                return (Array*)0;
            pre = p;
            }
        if (pre == (u32)$FFFFFFFF)
            return (Array*)0;
        // The loop's lines: nothing xcc does not take, nothing that may throw.
        Array* ll = new Array();
        Map* defIn = new Map();      // name -> its line, defined lp the loop
        Map* defBlk = new Map();     // name -> its block (Number), anywhere
        Map* defOut = new Map();     // name -> its line, defined outside
        for (u32 b = 0; b < nb; b = b + 1)
            {
            bool inside = ((Number*)lp.get(b)).asU32() != 0;
            for (u32 i = ((Number*)bs.get(b)).asU32(); i < ((Number*)be.get(b)).asU32(); i = i + 1)
                {
                String* l = (String*)fn.get(i);
                String* t = l.trimmed();
                if (inside)
                    ll.add((Object*)l);
                if (!t.hasPrefix(String.withCString("%")))
                    continue;
                u32 eq = t.byteIndexOf(String.withCString(" = "));
                if (eq == String.notFound())
                    continue;
                String* n = t.substringBytes(0, eq);
                defBlk.set((Hashable*)n, (Object*)Number.with(b));
                if (inside)
                    defIn.set((Hashable*)n, (Object*)t);
                else
                    defOut.set((Hashable*)n, (Object*)t);
                }
            }
        Array* bad = String.withCString(" invoke |landingpad| resume |callbr|indirectbr|blockaddress|musttail|%\"| alloca |va_arg|catchswitch|cleanuppad|catchpad| asm ").splitOnByte((u8)'|');
        for (u32 i = 0; i < ll.count(); i = i + 1)
            for (u32 q = 0; q < bad.count(); q = q + 1)
                if (((String*)ll.get(i)).contains((String*)bad.get(q)))
                    return (Array*)0;
        if (Languages.hasHandler(ll, 0, ll.count()))
            return (Array*)0;
        // The parameters' types, from the define line.
        Map* argTy = Languages.paramTypes((String*)fn.get(0));
        if (argTy == (Map*)0)
            return (Array*)0;
        // Live-ins: names the loop uses that are defined outside it.
        Array* ins = new Array();
        Array* insTy = new Array();
        Map* seen = new Map();
        for (u32 i = 0; i < ll.count(); i = i + 1)
            {
            Array* ns = Languages.namesIn(Languages.withoutMeta((String*)ll.get(i)));
            for (u32 q = 0; q < ns.count(); q = q + 1)
                {
                String* n = (String*)ns.get(q);
                if (seen.get((Hashable*)n) != (Object*)0 || defIn.get((Hashable*)n) != (Object*)0)
                    continue;
                String* ty = (String*)argTy.get((Hashable*)n);
                String* dl = (String*)defOut.get((Hashable*)n);
                if (ty == (String*)0 && dl != (String*)0)
                    {
                    ty = Languages.typeOfDef(dl);
                    if (ty == (String*)0)
                        return (Array*)0;
                    }
                if (ty == (String*)0)
                    continue;
                seen.set((Hashable*)n, (Object*)n);
                ins.add((Object*)n);
                insTy.add((Object*)ty);
                }
            }
        // Live-outs: names defined in the loop that a line outside uses.
        Array* outs = new Array();
        Array* outsTy = new Array();
        for (u32 b = 0; b < nb; b = b + 1)
            {
            if (((Number*)lp.get(b)).asU32() != 0)
                continue;
            for (u32 i = ((Number*)bs.get(b)).asU32(); i < ((Number*)be.get(b)).asU32(); i = i + 1)
                {
                Array* ns = Languages.namesIn(Languages.withoutMeta((String*)fn.get(i)));
                for (u32 q = 0; q < ns.count(); q = q + 1)
                    {
                    String* n = (String*)ns.get(q);
                    String* dl = (String*)defIn.get((Hashable*)n);
                    if (dl == (String*)0 || seen.get((Hashable*)n) != (Object*)0)
                        continue;
                    String* ty = Languages.typeOfDef(dl);
                    if (ty == (String*)0)
                        return (Array*)0;
                    seen.set((Hashable*)n, (Object*)n);
                    outs.add((Object*)n);
                    outsTy.add((Object*)ty);
                    }
                }
            }
        if (ins.count() > 48 || outs.count() > 32)
            return (Array*)0;
        // The exits: (block in the loop, block outside) edges, numbered.
        Array* exX = new Array();
        Array* exT = new Array();
        for (u32 b = 0; b < nb; b = b + 1)
            {
            if (((Number*)lp.get(b)).asU32() == 0)
                continue;
            Array* sb = (Array*)succ.get(b);
            for (u32 q = 0; q < sb.count(); q = q + 1)
                {
                u32 t = ((Number*)sb.get(q)).asU32();
                if (((Number*)lp.get(t)).asU32() != 0)
                    continue;
                exX.add((Object*)Number.with(b));
                exT.add((Object*)Number.with(t));
                }
            }
        if (exX.count() == 0)
            return (Array*)0;
        // The new function.
        String* tag = String.withFormat("xcl%u", k);
        String* nf = String.withFormat("%s$xcl%u", fname.cString(), k);
        String* params = new String();
        for (u32 q = 0; q < ins.count(); q = q + 1)
            params.appendFormat("%s%s %s", q == 0 ? "" : ", ", ((String*)insTy.get(q)).cString(), ((String*)ins.get(q)).cString());
        for (u32 q = 0; q < outs.count(); q = q + 1)
            params.appendFormat("%sptr %%%s.o%u", params.byteLength() == 0 ? "" : ", ", tag.cString(), q);
        String* attrs = Languages.attrGroupsOf((String*)fn.get(0));
        String* xf = String.withFormat("define internal i32 %s(%s)%s {\n%s.entry:\n  br label %%%s\n", nf.cString(), params.cString(),
                                       attrs.cString(), tag.cString(), ((String*)bl.get(h)).cString());
        String* preName = String.withFormat("%%%s", ((String*)bl.get(pre)).cString());
        for (u32 b = 0; b < nb; b = b + 1)
            {
            if (((Number*)lp.get(b)).asU32() == 0)
                continue;
            Map* ren = new Map();
            if (b == h)
                ren.set((Hashable*)preName, (Object*)String.withFormat("%%%s.entry", tag.cString()));
            for (u32 e = 0; e < exX.count(); e = e + 1)
                if (((Number*)exX.get(e)).asU32() == b)
                    ren.set((Hashable*)String.withFormat("%%%s", ((String*)bl.get(((Number*)exT.get(e)).asU32())).cString()),
                            (Object*)String.withFormat("%%%s.ret%u", tag.cString(), e));
            xf.append((String*)fn.get(((Number*)bs.get(b)).asU32() - 1));
            xf.appendCString("\n");
            for (u32 i = ((Number*)bs.get(b)).asU32(); i < ((Number*)be.get(b)).asU32(); i = i + 1)
                {
                xf.append(ren.count() > 0 ? Languages.renamed((String*)fn.get(i), ren) : (String*)fn.get(i));
                xf.appendCString("\n");
                }
            }
        for (u32 e = 0; e < exX.count(); e = e + 1)
            {
            u32 x = ((Number*)exX.get(e)).asU32();
            xf.appendFormat("%s.ret%u:\n", tag.cString(), e);
            for (u32 q = 0; q < outs.count(); q = q + 1)
                {
                u32 db = ((Number*)defBlk.get((Hashable*)outs.get(q))).asU32();
                if (Languages.domIn(idom, db, x))
                    xf.appendFormat("  store %s %s, ptr %%%s.o%u\n", ((String*)outsTy.get(q)).cString(),
                                    ((String*)outs.get(q)).cString(), tag.cString(), q);
                }
            xf.appendFormat("  ret i32 %u\n", e);
            }
        xf.appendCString("}\n");
        added.append(xf);
        // The caller: the loop's blocks give way to one that calls it.
        Map* outRen = new Map();
        for (u32 q = 0; q < outs.count(); q = q + 1)
            outRen.set((Hashable*)outs.get(q), (Object*)String.withFormat("%s.xo", ((String*)outs.get(q)).cString()));
        Array* res = new Array();
        res.add(fn.get(0));
        for (u32 b = 0; b < nb; b = b + 1)
            {
            u32 first = ((Number*)bs.get(b)).asU32();
            if (((Number*)lp.get(b)).asU32() != 0)
                {
                if (b != h)
                    continue;
                res.add(fn.get(first - 1));
                String* args = new String();
                for (u32 q = 0; q < ins.count(); q = q + 1)
                    args.appendFormat("%s%s %s", q == 0 ? "" : ", ", ((String*)insTy.get(q)).cString(), ((String*)ins.get(q)).cString());
                for (u32 q = 0; q < outs.count(); q = q + 1)
                    args.appendFormat("%sptr %%%s.o%u", args.byteLength() == 0 ? "" : ", ", tag.cString(), q);
                res.add((Object*)String.withFormat("  %%%s.r = call i32 %s(%s)", tag.cString(), nf.cString(), args.cString()));
                for (u32 q = 0; q < outs.count(); q = q + 1)
                    res.add((Object*)String.withFormat("  %s.xo = load %s, ptr %%%s.o%u", ((String*)outs.get(q)).cString(),
                                                       ((String*)outsTy.get(q)).cString(), tag.cString(), q));
                if (exX.count() == 1)
                    res.add((Object*)String.withFormat("  br label %%%s.d0", tag.cString()));
                else
                    {
                    res.add((Object*)String.withFormat("  switch i32 %%%s.r, label %%%s.d0 [", tag.cString(), tag.cString()));
                    for (u32 e = 1; e < exX.count(); e = e + 1)
                        res.add((Object*)String.withFormat("    i32 %u, label %%%s.d%u", e, tag.cString(), e));
                    res.add((Object*)String.withCString("  ]"));
                    }
                for (u32 e = 0; e < exX.count(); e = e + 1)
                    {
                    res.add((Object*)String.withFormat("%s.d%u:", tag.cString(), e));
                    res.add((Object*)String.withFormat("  br label %%%s", ((String*)bl.get(((Number*)exT.get(e)).asU32())).cString()));
                    }
                continue;
                }
            res.add(fn.get(first - 1));
            // The slots, at the top of the entry block.
            if (b == 0)
                for (u32 q = 0; q < outs.count(); q = q + 1)
                    res.add((Object*)String.withFormat("  %%%s.o%u = alloca %s", tag.cString(), q, ((String*)outsTy.get(q)).cString()));
            // An exit's phis: the edge from the loop is now the dispatch block's.
            Map* edgeRen = new Map();
            for (u32 e = 0; e < exT.count(); e = e + 1)
                if (((Number*)exT.get(e)).asU32() == b)
                    edgeRen.set((Hashable*)String.withFormat("%%%s", ((String*)bl.get(((Number*)exX.get(e)).asU32())).cString()),
                                (Object*)String.withFormat("%%%s.d%u", tag.cString(), e));
            for (u32 i = first; i < ((Number*)be.get(b)).asU32(); i = i + 1)
                {
                String* l = (String*)fn.get(i);
                if (outRen.count() > 0)
                    l = Languages.renamed(l, outRen);
                if (edgeRen.count() > 0 && l.contains(String.withCString(" = phi ")))
                    l = Languages.renamed(l, edgeRen);
                res.add((Object*)l);
                }
            }
        res.add(fn.get(fn.count() - 1));
        return res;
        }

    // The define line's attribute groups (` #3`), for the extracted function.
    static String* attrGroupsOf(String* d)
        {
        String* out = new String();
        u32 close = Languages.paramsEnd(d);
        if (close == String.notFound())
            return out;
        Array* ws = Languages.words(d.substringFromByte(close + 1));
        for (u32 i = 0; i < ws.count(); i = i + 1)
            {
            String* w = (String*)ws.get(i);
            if (w.hasPrefix(String.withCString("#")))
                out.appendFormat(" %s", w.cString());
            }
        return out;
        }

    // The index of the `)` that closes the define line's parameter list.
    static u32 paramsEnd(String* d)
        {
        u32 at = d.indexOfByte((u8)'@');
        if (at == String.notFound())
            return String.notFound();
        u32 open = Languages.byteFrom(d, (u8)'(', at);
        if (open == String.notFound())
            return String.notFound();
        u32 depth = 0;
        for (u32 i = open; i < d.byteLength(); i = i + 1)
            {
            u8 c = d.byteAt(i);
            if (c == (u8)'(')
                depth = depth + 1;
            else if (c == (u8)')')
                {
                depth = depth - 1;
                if (depth == 0)
                    return i;
                }
            }
        return String.notFound();
        }

    // Each named parameter's type (`ptr noundef %p` -> ptr); 0 for a list
    // not read.
    static Map* paramTypes(String* d)
        {
        Map* m = new Map();
        u32 at = d.indexOfByte((u8)'@');
        u32 open = at != String.notFound() ? Languages.byteFrom(d, (u8)'(', at) : String.notFound();
        u32 close = Languages.paramsEnd(d);
        if (open == String.notFound() || close == String.notFound())
            return (Map*)0;
        Array* ps = Languages.topLevelSplit(d.substringBytes(open + 1, close - open - 1));
        for (u32 i = 0; i < ps.count(); i = i + 1)
            {
            String* p = ((String*)ps.get(i)).trimmed();
            if (p.byteLength() == 0 || p.equals(String.withCString("...")))
                continue;
            String* ty = Languages.leadingType(p);
            u32 pc = String.notFound();
            for (u32 q = 0; q < p.byteLength(); q = q + 1)
                if (p.byteAt(q) == (u8)'%')
                    pc = q;
            if (ty == (String*)0 || pc == String.notFound())
                continue;
            m.set((Hashable*)p.substringFromByte(pc), (Object*)ty);
            }
        return m;
        }

    // s split at its top-level commas (not inside (), [], {} or <>).
    static Array* topLevelSplit(String* s)
        {
        Array* out = new Array();
        u32 depth = 0;
        u32 start = 0;
        for (u32 i = 0; i < s.byteLength(); i = i + 1)
            {
            u8 c = s.byteAt(i);
            if (c == (u8)'(' || c == (u8)'[' || c == (u8)'{' || c == (u8)'<')
                depth = depth + 1;
            else if ((c == (u8)')' || c == (u8)']' || c == (u8)'}' || c == (u8)'>') && depth > 0)
                depth = depth - 1;
            else if (c == (u8)',' && depth == 0)
                {
                out.add((Object*)s.substringBytes(start, i - start));
                start = i + 1;
                }
            }
        out.add((Object*)s.substringFromByte(start));
        return out;
        }

    // The type at the start of s: a bracketed one whole (`{ i32, i64 }`,
    // `<4 x float>`, `[8 x i8]`), else its first word.
    static String* leadingType(String* s)
        {
        String* t = s.trimmed();
        if (t.byteLength() == 0)
            return (String*)0;
        u8 c = t.byteAt(0);
        if (c == (u8)'{' || c == (u8)'<' || c == (u8)'[')
            {
            u32 depth = 0;
            for (u32 i = 0; i < t.byteLength(); i = i + 1)
                {
                u8 d = t.byteAt(i);
                if (d == (u8)'{' || d == (u8)'<' || d == (u8)'[' || d == (u8)'(')
                    depth = depth + 1;
                else if (d == (u8)'}' || d == (u8)'>' || d == (u8)']' || d == (u8)')')
                    {
                    depth = depth - 1;
                    if (depth == 0)
                        return t.substringBytes(0, i + 1);
                    }
                }
            return (String*)0;
            }
        u32 e = 0;
        while (e < t.byteLength() && t.byteAt(e) != (u8)' ' && t.byteAt(e) != (u8)',')
            e = e + 1;
        return t.substringBytes(0, e);
        }

    // The type of the value a definition line (`%x = ...`) makes; 0 for one
    // not read (the loop then stays).
    static String* typeOfDef(String* dl)
        {
        String* t = Languages.withoutMeta(dl.trimmed());
        u32 eq = t.byteIndexOf(String.withCString(" = "));
        if (eq == String.notFound())
            return (String*)0;
        String* r = t.substringFromByte(eq + 3).trimmed();
        Array* ws = Languages.words(r);
        if (ws.count() < 2)
            return (String*)0;
        String* op = (String*)ws.get(0);
        if (op.equals(String.withCString("tail")) || op.equals(String.withCString("notail")))
            {
            r = r.substringFromByte(op.byteLength() + 1).trimmed();
            ws = Languages.words(r);
            op = (String*)ws.get(0);
            }
        String* rest = r.substringFromByte(op.byteLength()).trimmed();
        Array* flags = String.withCString("nuw nsw exact disjoint nneg fast nnan ninf nsz arcp contract afn reassoc samesign volatile inbounds nusw").splitOnByte((u8)' ');
        bool more = true;
        while (more)
            {
            more = false;
            for (u32 q = 0; q < flags.count(); q = q + 1)
                {
                String* f = (String*)flags.get(q);
                if (rest.hasPrefix(f.appending(String.withCString(" "))))
                    {
                    rest = rest.substringFromByte(f.byteLength() + 1).trimmed();
                    more = true;
                    }
                }
            }
        Array* same = String.withCString("add sub mul udiv sdiv urem srem shl lshr ashr and or xor fadd fsub fmul fdiv frem fneg").splitOnByte((u8)' ');
        for (u32 q = 0; q < same.count(); q = q + 1)
            if (op.equals((String*)same.get(q)))
                return Languages.leadingType(rest);
        if (op.equals(String.withCString("freeze")) || op.equals(String.withCString("load")) || op.equals(String.withCString("phi"))
            || op.equals(String.withCString("insertvalue")) || op.equals(String.withCString("insertelement")))
            return Languages.leadingType(rest);
        if (op.equals(String.withCString("icmp")) || op.equals(String.withCString("fcmp")))
            {
            Array* cw = Languages.words(rest);
            if (cw.count() < 2 || ((String*)cw.get(1)).hasPrefix(String.withCString("<")))
                return (String*)0;
            return String.withCString("i1");
            }
        if (op.equals(String.withCString("getelementptr")) || op.equals(String.withCString("alloca")))
            return rest.contains(String.withCString("<")) ? (String*)0 : String.withCString("ptr");
        if (op.equals(String.withCString("select")))
            {
            u32 c = rest.byteIndexOf(String.withCString(", "));
            return c == String.notFound() ? (String*)0 : Languages.leadingType(rest.substringFromByte(c + 2));
            }
        Array* casts = String.withCString("trunc zext sext fptrunc fpext fptoui fptosi uitofp sitofp ptrtoint inttoptr bitcast addrspacecast").splitOnByte((u8)' ');
        for (u32 q = 0; q < casts.count(); q = q + 1)
            if (op.equals((String*)casts.get(q)))
                {
                u32 to = String.notFound();
                String* key = String.withCString(" to ");
                for (u32 p = rest.byteIndexOf(key); p != String.notFound(); p = rest.byteIndexOf(key, p + 1))
                    to = p;
                return to == String.notFound() ? (String*)0 : Languages.leadingType(rest.substringFromByte(to + 4));
                }
        if (op.equals(String.withCString("extractelement")))
            {
            String* v = Languages.leadingType(rest);
            u32 x = v != (String*)0 ? v.byteIndexOf(String.withCString(" x ")) : String.notFound();
            return x == String.notFound() ? (String*)0 : v.substringBytes(x + 3, v.byteLength() - x - 4).trimmed();
            }
        if (op.equals(String.withCString("extractvalue")))
            {
            String* agg = Languages.leadingType(rest);
            if (agg == (String*)0)
                return (String*)0;
            Array* idx = Languages.topLevelSplit(rest.substringFromByte(agg.byteLength()));
            if (idx.count() != 2)
                return (String*)0;
            i64 n = Languages.intOf(((String*)idx.get(1)).trimmed());
            if (agg.hasPrefix(String.withCString("{")))
                {
                Array* fs = Languages.topLevelSplit(agg.substringBytes(1, agg.byteLength() - 2));
                return n < (i64)fs.count() ? ((String*)fs.get((u32)n)).trimmed() : (String*)0;
                }
            if (agg.hasPrefix(String.withCString("[")))
                {
                u32 x = agg.byteIndexOf(String.withCString(" x "));
                return x == String.notFound() ? (String*)0 : agg.substringBytes(x + 3, agg.byteLength() - x - 4).trimmed();
                }
            return (String*)0;
            }
        // A call, or an invoke (its result typed as a call's).
        if (op.equals(String.withCString("call")) || op.equals(String.withCString("invoke")))
            {
            u32 at = rest.indexOfByte((u8)'@');
            if (at == String.notFound())
                return (String*)0;
            String* before = rest.substringBytes(0, at).trimmed();
            // A signature before the callee (`i32 (ptr, ...) @printf`).
            if (before.byteLength() > 0 && before.byteAt(before.byteLength() - 1) == (u8)')')
                {
                u32 depth = 0;
                u32 q = before.byteLength();
                while (q > 0)
                    {
                    q = q - 1;
                    u8 c = before.byteAt(q);
                    if (c == (u8)')')
                        depth = depth + 1;
                    else if (c == (u8)'(')
                        {
                        depth = depth - 1;
                        if (depth == 0)
                            break;
                        }
                    }
                before = before.substringBytes(0, q).trimmed();
                }
            if (before.byteLength() == 0)
                return (String*)0;
            u8 last = before.byteAt(before.byteLength() - 1);
            String* ty = (String*)0;
            if (last == (u8)'}' || last == (u8)'>' || last == (u8)']')
                {
                u32 depth = 0;
                u32 q = before.byteLength();
                while (q > 0)
                    {
                    q = q - 1;
                    u8 c = before.byteAt(q);
                    if (c == (u8)'}' || c == (u8)'>' || c == (u8)']')
                        depth = depth + 1;
                    else if (c == (u8)'{' || c == (u8)'<' || c == (u8)'[')
                        {
                        depth = depth - 1;
                        if (depth == 0)
                            break;
                        }
                    }
                ty = before.substringFromByte(q);
                }
            else
                {
                Array* bw = Languages.words(before);
                ty = (String*)bw.get(bw.count() - 1);
                }
            return ty.equals(String.withCString("void")) ? (String*)0 : ty;
            }
        return (String*)0;
        }

    // Whether `@name` is the C++ standard library's (namespace std): a
    // template it instantiates with a lambda has internal linkage, not an
    // ODR copy's, yet it is the library's code, for clang's passes to inline
    // into the caller, never xcc's to take.
    static bool isStd(String* n)
        {
        String* b = n.hasPrefix(String.withCString("@\"")) ? n.substringFromByte(2) : n.substringFromByte(1);
        // libstdc++'s own namespaces too: its parallel algorithms run in
        // __pstl (serially, without TBB), its iterators in __gnu_cxx.
        return b.hasPrefix(String.withCString("_ZNSt")) || b.hasPrefix(String.withCString("_ZNKSt")) || b.hasPrefix(String.withCString("_ZSt"))
            || b.hasPrefix(String.withCString("_ZN6__pstl")) || b.hasPrefix(String.withCString("_ZNK6__pstl"))
            || b.hasPrefix(String.withCString("_ZN9__gnu_cxx")) || b.hasPrefix(String.withCString("_ZNK9__gnu_cxx"));
        }

    // Whether `@name` is a lambda's call operator (`...$_0clE...` for a
    // named local closure type, `...UlRjE_clE...` for an unnamed one): its
    // body belongs inside the loop that calls it (a std::for_each's), so it
    // is never kept out of its callers.
    static bool isLambda(String* n)
        {
        return n.contains(String.withCString("clE")) && (n.contains(String.withCString("$_")) || n.contains(String.withCString("Ul")));
        }

    static void setWholeProgram(bool b) { gLangWholeProgram = b; }

    // Whether xcc leaves the function of define line l to clang for its
    // linkage: an ODR copy outside a whole-program build, and always one
    // defined elsewhere too (available_externally, weak, comdat any).
    static bool notOurs(String* l)
        {
        if (!Languages.isOdr(l))
            return false;
        if (!gLangWholeProgram)
            return true;
        u32 at = l.indexOfByte((u8)'@');
        String* head = at != String.notFound() ? l.substringBytes(0, at) : l;
        return !(head.contains(String.withCString(" linkonce_odr ")) || head.contains(String.withCString(" linkonce ")));
        }

    // The passed text with every function on the C calling convention:
    // LLVM's -O1 gives each internal function `fastcc`, which the reader does
    // not take in a call (a caller of one was left to clang, perlin's render
    // calling shade), and both halves must agree on it. On the define and
    // declare lines and the calls; a string constant is a global's line.
    static String* plainCallingConv(String* text)
        {
        if (!text.contains(String.withCString(" fastcc ")))
            return text;
        Array* lines = text.splitOnByte((u8)10);
        String* out = new String();
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.contains(String.withCString(" fastcc ")))
                {
                if (l.hasPrefix(String.withCString("define ")) || l.hasPrefix(String.withCString("declare ")))
                    l = l.replacing(String.withCString(" fastcc "), String.withCString(" "));
                else if (!l.hasPrefix(String.withCString("@")))
                    {
                    l = l.replacing(String.withCString("call fastcc "), String.withCString("call "));
                    l = l.replacing(String.withCString("invoke fastcc "), String.withCString("invoke "));
                    }
                }
            out.append(l);
            if (i + 1 < lines.count())
                out.appendByte((u8)10);
            }
        return out;
        }

    // The read text with each zero-initialised global of a struct that is
    // one array (`%"struct.std::__1::array" = type { [4096 x double] }`,
    // a std::array) declared as that array: the same bytes, which the
    // reader then takes as an array of elements.
    static String* plainArrays(String* text)
        {
        Array* lines = text.splitOnByte((u8)10);
        Map* one = new Map();
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("%")) || !l.contains(String.withCString(" = type { [")))
                continue;
            u32 at = l.byteIndexOf(String.withCString(" = type { ["));
            String* body = l.substringFromByte(at + 11);
            u32 close = Languages.byteFrom(body, (u8)']', 0);
            if (close == String.notFound() || !body.substringFromByte(close).equals(String.withCString("] }")))
                continue;
            one.set((Hashable*)l.substringBytes(0, at), (Object*)String.withFormat("[%s]", body.substringBytes(0, close).cString()));
            }
        if (one.count() == 0)
            return text;
        String* out = new String();
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("@")) && l.contains(String.withCString(" zeroinitializer")))
                {
                Array* ks = one.allKeys();
                for (u32 k = 0; k < ks.count(); k = k + 1)
                    {
                    String* ty = (String*)ks.get(k);
                    String* g = String.withFormat(" global %s zeroinitializer", ty.cString());
                    if (l.contains(g))
                        l = l.replacing(g, String.withFormat(" global %s zeroinitializer", ((String*)one.get((Hashable*)ty)).cString()));
                    }
                }
            out.append(l);
            if (i + 1 < lines.count())
                out.appendCString("\n");
            }
        return out;
        }

    // Loops that count bytes (clang's passes turn an iterator over a
    // std::array or a vector's elements into `idx += 4` and
    // `getelementptr i8, ptr B, i64 %idx`), in a function's body lines
    // [from, end): the header has
    //     %idx = phi i64 [ 0, %pre ], [ %add, %latch ]
    //     %c = icmp eq i64 %idx, E
    // with %add = add ... i64 %idx, S (S a constant, E a constant multiple
    // of it), %idx used otherwise only by `getelementptr inbounds i8, ptr B,
    // i64 %idx` whose every load and store has one type of size S. Such a
    // loop counts elements: %idx's phi counts by 1, each address is
    // `getelementptr inbounds T, ptr B, i64 %idx`, and the test is against
    // E / S (counted() then writes it `ult`).
    static void byteCounts(Array* lines, u32 from, u32 end)
        {
        for (u32 i = from; i < end; i = i + 1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            // The start 0 in either place (an extracted loop's entry edge
            // comes second).
            if (!t.contains(String.withCString(" = phi i64 [")) || !t.contains(String.withCString("[ 0, ")))
                continue;
            String* idx = t.substringBytes(0, Languages.byteFrom(t, (u8)' ', 0));
            // Its step: `add ... i64 idx, S`.
            Array* ins = t.substringFromByte(t.byteIndexOf(String.withCString(" = phi i64 ")) + 11).splitOnByte((u8)'[');
            String* addv = (String*)0;
            for (u32 q = 0; q < ins.count(); q = q + 1)
                {
                String* e = ((String*)ins.get(q)).trimmed();
                u32 comma = Languages.byteFrom(e, (u8)',', 0);
                if (e.byteLength() == 0 || comma == String.notFound())
                    continue;
                String* v = e.substringBytes(0, comma).trimmed();
                if (!v.equals(String.withCString("0")))
                    addv = v;
                }
            if (addv == (String*)0)
                continue;
            u32 addAt = String.notFound();
            i64 step = 0;
            for (u32 k = from; k < end && addAt == String.notFound(); k = k + 1)
                {
                String* m = ((String*)lines.get(k)).trimmed();
                if (!m.hasPrefix(addv.appending(String.withCString(" = add "))))
                    continue;
                String* tail = String.withFormat(" i64 %s, ", idx.cString());
                u32 p = m.byteIndexOf(tail);
                if (p == String.notFound())
                    break;
                String* rest_ = m.substringFromByte(p + tail.byteLength());
                u32 e = 0;
                while (e < rest_.byteLength() && rest_.byteAt(e) >= (u8)'0' && rest_.byteAt(e) <= (u8)'9')
                    e = e + 1;
                step = Languages.intOf(rest_.substringBytes(0, e));
                addAt = k;
                }
            if (addAt == String.notFound() || step <= 1)
                continue;
            // Every other use: the compare, the add, and i8 GEPs.
            u32 cmpAt = String.notFound();
            i64 bound = 0;
            Array* geps = new Array();
            bool ok = true;
            // The test and the addresses may use the count or the counted
            // step (libstdc++ tests and indexes `idx + S`): both are counts
            // of elements once each is a count by 1.
            String* cmpV = (String*)0;
            for (u32 k = from; k < end && ok; k = k + 1)
                {
                if (k == i || k == addAt)
                    continue;
                String* m = ((String*)lines.get(k)).trimmed();
                bool ui = Languages.uses(lines, k, k + 1, idx) != 0;
                bool ua = Languages.uses(lines, k, k + 1, addv) != 0;
                if (!ui && !ua)
                    continue;
                if (ui && ua)
                    {
                    ok = false;
                    continue;
                    }
                String* v = ui ? idx : addv;
                String* cmpHead = String.withFormat("= icmp eq i64 %s, ", v.cString());
                if (m.contains(cmpHead))
                    {
                    String* r = m.substringFromByte(m.byteIndexOf(cmpHead) + cmpHead.byteLength());
                    u32 e = 0;
                    while (e < r.byteLength() && r.byteAt(e) >= (u8)'0' && r.byteAt(e) <= (u8)'9')
                        e = e + 1;
                    bound = Languages.intOf(r.substringBytes(0, e));
                    ok = bound > 0 && bound % step == 0 && cmpAt == String.notFound();
                    cmpAt = k;
                    cmpV = v;
                    }
                else if (Languages.isByteGep(m) && m.contains(String.withFormat(", i64 %s", v.cString())))
                    geps.add((Object*)Number.with(k));
                else
                    ok = false;
                }
            if (!ok || cmpAt == String.notFound() || geps.count() == 0)
                continue;
            // Each address's accesses: one type, of the step's size.
            Array* tys = new Array();
            for (u32 g = 0; g < geps.count() && ok; g = g + 1)
                {
                String* m = ((String*)lines.get(((Number*)geps.get(g)).asU32())).trimmed();
                String* pv = m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0));
                String* ty = Languages.accessType(lines, from, end, pv);
                ok = ty != (String*)0 && Languages.sizeOf(ty) == step;
                tys.add((Object*)ty);
                }
            if (!ok)
                continue;
            for (u32 g = 0; g < geps.count(); g = g + 1)
                {
                u32 k = ((Number*)geps.get(g)).asU32();
                String* m = (String*)lines.get(k);
                lines.set(k, (Object*)Languages.typedGep(m, (String*)tys.get(g)));
                }
            String* am = (String*)lines.get(addAt);
            lines.set(addAt, (Object*)am.replacing(String.withFormat(" i64 %s, %ld", idx.cString(), step),
                                                   String.withFormat(" i64 %s, 1", idx.cString())));
            String* cm = (String*)lines.get(cmpAt);
            lines.set(cmpAt, (Object*)cm.replacing(String.withFormat("icmp eq i64 %s, %ld", cmpV.cString(), bound),
                                                   String.withFormat("icmp eq i64 %s, %ld", cmpV.cString(), bound / step)));
            }
        }

    // Whether m is `%x = getelementptr [inbounds] [nuw] i8, ptr ...` (LLVM
    // 20 and later print `inbounds nuw`).
    static bool isByteGep(String* m)
        {
        return m.contains(String.withCString(" = getelementptr inbounds i8, ptr ")) || m.contains(String.withCString(" = getelementptr inbounds nuw i8, ptr "))
               || m.contains(String.withCString(" = getelementptr nuw i8, ptr ")) || m.contains(String.withCString(" = getelementptr i8, ptr "));
        }

    // A byte GEP (isByteGep) as one over elements of type t.
    static String* typedGep(String* m, String* t)
        {
        String* typed = String.withFormat(" = getelementptr inbounds %s, ptr ", t.cString());
        String* forms[4];
        forms[0] = String.withCString(" = getelementptr inbounds nuw i8, ptr ");
        forms[1] = String.withCString(" = getelementptr inbounds i8, ptr ");
        forms[2] = String.withCString(" = getelementptr nuw i8, ptr ");
        forms[3] = String.withCString(" = getelementptr i8, ptr ");
        for (u32 q = 0; q < 4; q = q + 1)
            if (m.contains(forms[q]))
                return m.replacing(forms[q], typed);
        return m;
        }

    // Whether a define line's linkage lets another object define it too.
    static bool isOdr(String* l)
        {
        u32 at = l.indexOfByte((u8)'@');
        String* head = at != String.notFound() ? l.substringBytes(0, at) : l;
        return head.contains(String.withCString(" linkonce")) || head.contains(String.withCString(" weak"))
               || head.contains(String.withCString(" available_externally"))
               || l.contains(String.withCString(" comdat"));
        }

    // Whether the body lines [from, end) branch back to a block already
    // seen: a loop (the current block included, a loop of one block).
    static bool hasLoop(Array* lines, u32 from, u32 end)
        {
        Map* seen = new Map();
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() == 0)
                continue;
            if (l.byteAt(0) != (u8)' ' && l.byteAt(0) != (u8)';')
                {
                u32 colon = l.indexOfByte((u8)':');
                if (colon != String.notFound())
                    seen.set((Hashable*)l.substringBytes(0, colon), (Object*)l);
                continue;
                }
            String* key = String.withCString("label %");
            for (u32 p = l.byteIndexOf(key); p != String.notFound(); p = l.byteIndexOf(key, p + 1))
                {
                u32 s = p + key.byteLength();
                u32 e = s;
                while (e < l.byteLength() && l.byteAt(e) != (u8)',' && l.byteAt(e) != (u8)' ' && l.byteAt(e) != (u8)']')
                    e = e + 1;
                if (e > s && seen.get((Hashable*)l.substringBytes(s, e - s)) != (Object*)0)
                    return true;
                }
            }
        return false;
        }

    // What cannot throw: each attribute group `#N` with nounwind, and each
    // function `@name` declared or defined with one.
    static Map* nounwindNames(Array* lines)
        {
        Map* m = new Map();
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("attributes #")) && l.contains(String.withCString(" nounwind")))
                {
                u32 sp = Languages.byteFrom(l, (u8)' ', 11);
                if (sp != String.notFound())
                    m.set((Hashable*)l.substringBytes(11, sp - 11), (Object*)l);
                }
            }
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define ")) && !l.hasPrefix(String.withCString("declare ")))
                continue;
            String* name = Languages.calleeOf(l, 0);
            if (name != (String*)0 && Languages.hasGroupIn(l, m))
                m.set((Hashable*)name, (Object*)l);
            }
        return m;
        }

    // Whether [from, end) has an exception handler: an invoke (a call with a
    // landing pad), a landing pad, a resume, or a Windows funclet pad. xcc
    // reads none of them; a function without one only lets an exception
    // pass through it, which its unwind tables (every target) describe.
    static bool hasHandler(Array* lines, u32 from, u32 end)
        {
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.contains(String.withCString(" invoke ")) || l.contains(String.withCString(" landingpad "))
                || l.contains(String.withCString("resume ")) || l.contains(String.withCString(" cleanuppad "))
                || l.contains(String.withCString(" catchpad ")) || l.contains(String.withCString(" catchswitch ")))
                return true;
            }
        return false;
        }

    // The `@name` called (or defined) at or after `from`: the first `@` word
    // followed by `(`; 0 for a call through a pointer.
    static String* calleeOf(String* l, u32 from)
        {
        u32 at = Languages.byteFrom(l, (u8)'@', from);
        while (at != String.notFound())
            {
            u32 e = at + 1;
            if (e < l.byteLength() && l.byteAt(e) == (u8)'"')
                {
                e = e + 1;
                while (e < l.byteLength() && l.byteAt(e) != (u8)'"')
                    e = e + 1;
                e = e + 1;
                }
            else
                while (e < l.byteLength() && l.byteAt(e) != (u8)'(' && l.byteAt(e) != (u8)' ' && l.byteAt(e) != (u8)',')
                    e = e + 1;
            if (e < l.byteLength() && l.byteAt(e) == (u8)'(')
                return l.substringBytes(at, e - at);
            at = Languages.byteFrom(l, (u8)'@', e);
            }
        return (String*)0;
        }

    // The first c in s at or after `from`, or String.notFound().
    static u32 byteFrom(String* s, u8 c, u32 from)
        {
        for (u32 i = from; i < s.byteLength(); i = i + 1)
            if (s.byteAt(i) == c)
                return i;
        return String.notFound();
        }

    // Whether the line names an attribute group `#N` that is in m.
    static bool hasGroupIn(String* l, Map* m)
        {
        for (u32 p = Languages.byteFrom(l, (u8)'#', 0); p != String.notFound(); p = Languages.byteFrom(l, (u8)'#', p + 1))
            {
            u32 e = p + 1;
            while (e < l.byteLength() && l.byteAt(e) >= (u8)'0' && l.byteAt(e) <= (u8)'9')
                e = e + 1;
            if (e > p + 1 && m.get((Hashable*)l.substringBytes(p, e - p)) != (Object*)0)
                return true;
            }
        return false;
        }

    // The IR before the passes, with each function xcc may take marked
    // noinline (a loop, not an ODR copy, not already alwaysinline), so that
    // clang's -O1 inlines the small functions into its loops, and not its
    // loops into a caller xcc leaves to clang.
    static String* markNoinline(String* text)
        {
        return Languages.markNoinlineOf(text, Languages.loopNames(text));
        }

    // The functions markNoinline marks in text: defined, not ODR copies,
    // with a loop. A map from each `@name` to its define line.
    static Map* loopNames(String* text)
        {
        Map* names = new Map();
        Array* lines = text.splitOnByte((u8)10);
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define ")))
                {
                i = i + 1;
                continue;
                }
            u32 end = i + 1;
            while (end < lines.count() && !((String*)lines.get(end)).equals(String.withCString("}")))
                end = end + 1;
            String* n = Languages.calleeOf(l, 0);
            if (n != (String*)0 && !Languages.notOurs(l) && !Languages.isStd(n) && !Languages.isLambda(n) && Languages.hasLoop(lines, i + 1, end))
                names.set((Hashable*)n, (Object*)l);
            i = end + 1;
            }
        return names;
        }

    // Every function of text clang's passes could inline that xcc might
    // take: defined, not an ODR copy, not the standard library's, not a
    // lambda's call operator. The probe run keeps them all out of their
    // callers, to see which have loops once their own callees are inlined.
    static Map* userFunctions(String* text)
        {
        Map* names = new Map();
        Map* inner = Languages.calledInLoops(text);
        Array* lines = text.splitOnByte((u8)10);
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define ")))
                continue;
            String* n = Languages.calleeOf(l, 0);
            if (n != (String*)0 && !Languages.notOurs(l) && !Languages.isStd(n) && !Languages.isLambda(n)
                && inner.get((Hashable*)n) == (Object*)0)
                names.set((Hashable*)n, (Object*)l);
            }
        return names;
        }

    // The functions called from inside a loop of another (in clang's own
    // IR, a loop's blocks lie between its header and the branch back to
    // it): a helper such as perlin's shade, which belongs inlined in its
    // caller's loop for that loop to become a block, not kept out.
    static Map* calledInLoops(String* text)
        {
        Map* inner = new Map();
        Array* lines = text.splitOnByte((u8)10);
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define ")))
                {
                i = i + 1;
                continue;
                }
            String* self_ = Languages.calleeOf(l, 0);
            u32 end = i + 1;
            while (end < lines.count() && !((String*)lines.get(end)).equals(String.withCString("}")))
                end = end + 1;
            Map* labelAt = new Map();
            for (u32 k = i + 1; k < end; k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ' && m.byteAt(0) != (u8)';')
                    {
                    u32 colon = Languages.byteFrom(m, (u8)':', 0);
                    if (colon != String.notFound())
                        labelAt.set((Hashable*)m.substringBytes(0, colon), (Object*)Number.with(k));
                    continue;
                    }
                // A branch back: lines from its target's label to here.
                String* key = String.withCString("label %");
                for (u32 p = m.byteIndexOf(key); p != String.notFound(); p = m.byteIndexOf(key, p + 1))
                    {
                    u32 s0 = p + key.byteLength();
                    u32 e = s0;
                    while (e < m.byteLength() && m.byteAt(e) != (u8)',' && m.byteAt(e) != (u8)' ')
                        e = e + 1;
                    Number* h = (Number*)labelAt.get((Hashable*)m.substringBytes(s0, e - s0));
                    if (h == (Number*)0)
                        continue;
                    for (u32 q = h.asU32(); q < k; q = q + 1)
                        {
                        String* c = (String*)lines.get(q);
                        u32 at = c.byteIndexOf(String.withCString(" call "));
                        if (at == String.notFound())
                            continue;
                        String* callee = Languages.calleeOf(c, at);
                        if (callee != (String*)0 && (self_ == (String*)0 || !callee.equals(self_)))
                            inner.set((Hashable*)callee, (Object*)c);
                        }
                    }
                }
            i = end + 1;
            }
        return inner;
        }

    // text with each function of `names` marked noinline (not one already
    // alwaysinline or noinline).
    static String* markNoinlineOf(String* text, Map* names)
        {
        Array* lines = text.splitOnByte((u8)10);
        Map* always = new Map();
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("attributes #")) && (l.contains(String.withCString(" alwaysinline"))
                || l.contains(String.withCString(" noinline"))))
                {
                u32 sp = Languages.byteFrom(l, (u8)' ', 11);
                if (sp != String.notFound())
                    always.set((Hashable*)l.substringBytes(11, sp - 11), (Object*)l);
                }
            }
        String* out = new String();
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            String* ln = l.hasPrefix(String.withCString("define ")) ? Languages.calleeOf(l, 0) : (String*)0;
            if (ln != (String*)0 && names.get((Hashable*)ln) != (Object*)0 && !Languages.hasGroupIn(l, always))
                {
                String* d = Languages.declarationOf(l);
                if (d != (String*)0)
                    {
                    // After the parameter list and any unnamed_addr (which
                    // LLVM wants before the attributes): `define ... @f(...)
                    // unnamed_addr noinline #0 {`.
                    u32 q = d.byteLength() - 7 + 6;
                    String* rest_ = l.substringFromByte(q);
                    if (rest_.hasPrefix(String.withCString(" local_unnamed_addr")))
                        q = q + 19;
                    else if (rest_.hasPrefix(String.withCString(" unnamed_addr")))
                        q = q + 13;
                    l = l.substringBytes(0, q).appending(String.withCString(" noinline")).appending(l.substringFromByte(q));
                    }
                }
            out.append(l);
            if (i + 1 < lines.count())
                out.appendCString("\n");
            i = i + 1;
            }
        return out;
        }

    // The read build's IR (after loopFunctions) with each function it would
    // give xcc kept only where clang's build has it too, with everything it
    // names: each function it calls defined or declared there, each global it
    // names defined there by the same line. Any other becomes a declaration,
    // and stays clang's (as the first build compiles it).
    static String* takeFrom(String* readText, String* clangText)
        {
        Map* cfuncs = new Map();
        Map* cglobs = new Map();
        Languages.symbolsOf(clangText, cfuncs, cglobs);
        Map* rfuncs = new Map();
        Map* rglobs = new Map();
        Languages.symbolsOf(readText, rfuncs, rglobs);
        Map* ccalls = (Map*)0;
        Array* lines = readText.splitOnByte((u8)10);
        String* out = new String();
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("define ")))
                {
                out.append(l);
                out.appendCString("\n");
                i = i + 1;
                continue;
                }
            u32 end = i + 1;
            while (end < lines.count() && !((String*)lines.get(end)).equals(String.withCString("}")))
                end = end + 1;
            String* n = Languages.calleeOf(l, 0);
            // A quoted name has no plain `_xclib` twin: not taken.
            bool ok = n != (String*)0 && !n.hasPrefix(String.withCString("@\""))
                      && cfuncs.get((Hashable*)n) != (Object*)0
                      && ((String*)cfuncs.get((Hashable*)n)).hasPrefix(String.withCString("define "));
            for (u32 k = i + 1; k < end && ok; k = k + 1)
                ok = Languages.namesAllIn((String*)lines.get(k), cfuncs, cglobs, rglobs);
            if (ok)
                {
                for (u32 k = i; k <= end && k < lines.count(); k = k + 1)
                    {
                    out.append((String*)lines.get(k));
                    out.appendCString("\n");
                    }
                // clang's own version, which xcc's calls if it makes no block
                // of it (libFallback): `<name>_xclib`. Only where clang's
                // version calls what this one does not (libc++'s parallel
                // backend, where the read build has the serial loop inlined):
                // elsewhere the two are one function, and xcc's code is
                // built for the target CPU where clang's half is not (#705).
                if (ccalls == (Map*)0)
                    ccalls = Languages.callsByFunction(clangText);
                Map* mine = new Map();
                for (u32 k = i + 1; k < end; k = k + 1)
                    Languages.addCalls((String*)lines.get(k), mine);
                bool differs = Languages.callsMore(n, mine, ccalls, new Map());
                String* d = differs ? Languages.declarationOf(l) : (String*)0;
                if (d != (String*)0)
                    {
                    out.append(d.replacing(n.appending(String.withCString("(")), n.appending(String.withCString("_xclib("))));
                    out.appendCString("\n");
                    }
                }
            else
                {
                String* d = Languages.declarationOf(l);
                if (d != (String*)0)
                    {
                    out.append(d);
                    out.appendCString("\n");
                    }
                }
            i = end + 1;
            }
        return out;
        }

    // The rest's text with clang's own definition of each function the
    // reader took from the read build (each `@<name>_xclib` it declares)
    // added as `@<name>_xclib`, external, its globals renamed as the rest's
    // are: xcc's version calls it where it makes no block (libFallback).
    static String* keepClangCopies(String* restText, String* clangText, String* readText, LlvmReader* r)
        {
        Array* rl = readText.splitOnByte((u8)10);
        Map* want = new Map();
        for (u32 i = 0; i < rl.count(); i = i + 1)
            {
            String* l = (String*)rl.get(i);
            if (!l.hasPrefix(String.withCString("declare ")) || !l.contains(String.withCString("_xclib(")))
                continue;
            String* n = Languages.calleeOf(l, 0);
            if (n != (String*)0 && n.hasSuffix(String.withCString("_xclib")))
                want.set((Hashable*)n.substringBytes(0, n.byteLength() - 6), (Object*)n);
            }
        if (want.count() == 0)
            return restText;
        String* out = String.withString(restText);
        Array* cl = clangText.splitOnByte((u8)10);
        u32 i = 0;
        while (i < cl.count())
            {
            String* l = (String*)cl.get(i);
            String* n = l.hasPrefix(String.withCString("define ")) ? Languages.calleeOf(l, 0) : (String*)0;
            if (n == (String*)0 || want.get((Hashable*)n) == (Object*)0)
                {
                i = i + 1;
                continue;
                }
            out.appendCString("\n");
            // Without its debug information: the function it copies keeps
            // its subprogram, and one subprogram attached to two functions
            // makes clang drop the half's debug information, with a warning.
            // Named `_xclib` before the globals are renamed: a name kept to
            // its file would otherwise take its suffix first (noteLocalNames).
            String* head = LlvmReader.external(r.renamed(l.replacing(n.appending(String.withCString("(")),
                                                                     n.appending(String.withCString("_xclib(")))));
            // Out of any COMDAT group: the group bears the original's name,
            // which the copy no longer has ("use of undefined comdat").
            head = Languages.withoutComdat(head);
            // Kept even where clang inlines it everywhere: xcc's half calls it.
            head = head.replacing(String.withCString("define linkonce_odr "), String.withCString("define weak_odr "))
                       .replacing(String.withCString("define linkonce "), String.withCString("define weak "));
            out.append(Languages.withoutDbg(head));
            out.appendCString("\n");
            i = i + 1;
            while (i < cl.count() && !((String*)cl.get(i)).equals(String.withCString("}")))
                {
                String* bl = (String*)cl.get(i);
                if (!bl.trimmed().hasPrefix(String.withCString("#dbg_")))
                    {
                    out.append(Languages.withoutDbg(r.renamed(bl)));
                    out.appendCString("\n");
                    }
                i = i + 1;
                }
            out.appendCString("}\n");
            i = i + 1;
            }
        return out;
        }

    // A define line without its ` comdat` / ` comdat($name)`.
    static String* withoutComdat(String* l)
        {
        u32 p = l.byteIndexOf(String.withCString(" comdat"));
        if (p == String.notFound())
            return l;
        u32 e = p + 7;
        if (e < l.byteLength() && l.byteAt(e) == (u8)'(')
            {
            while (e < l.byteLength() && l.byteAt(e) != (u8)')')
                e = e + 1;
            e = e + 1;
            }
        return l.substringBytes(0, p).appending(l.substringFromByte(e));
        }

    // A line without its `!dbg !N` attachments.
    static String* withoutDbg(String* l)
        {
        String* key = String.withCString(" !dbg !");
        u32 p = l.byteIndexOf(key);
        while (p != String.notFound())
            {
            u32 e = p + key.byteLength();
            while (e < l.byteLength() && l.byteAt(e) >= (u8)'0' && l.byteAt(e) <= (u8)'9')
                e = e + 1;
            u32 b = p > 0 && l.byteAt(p - 1) == (u8)',' ? p - 1 : p;
            l = l.substringBytes(0, b).appending(l.substringFromByte(e));
            p = l.byteIndexOf(key);
            }
        return l;
        }

    // The functions (`@name` -> its define or declare line) and globals
    // (`@name` -> its definition line) of an IR text.
    static void symbolsOf(String* text, Map* funcs, Map* globs)
        {
        Array* lines = text.splitOnByte((u8)10);
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(String.withCString("define ")) || l.hasPrefix(String.withCString("declare ")))
                {
                String* n = Languages.calleeOf(l, 0);
                if (n != (String*)0 && (funcs.get((Hashable*)n) == (Object*)0 || l.hasPrefix(String.withCString("define "))))
                    funcs.set((Hashable*)n, (Object*)l);
                }
            else if (l.hasPrefix(String.withCString("@")))
                {
                u32 sp = Languages.byteFrom(l, (u8)' ', 0);
                if (sp != String.notFound())
                    globs.set((Hashable*)l.substringBytes(0, sp), (Object*)l);
                }
            }
        }

    // Each function the text defines -> the functions its body calls (a
    // Map of their `@name`s, intrinsics left out).
    static Map* callsByFunction(String* text)
        {
        Map* all = new Map();
        Array* lines = text.splitOnByte((u8)10);
        u32 i = 0;
        while (i < lines.count())
            {
            String* l = (String*)lines.get(i);
            String* n = l.hasPrefix(String.withCString("define ")) ? Languages.calleeOf(l, 0) : (String*)0;
            i = i + 1;
            if (n == (String*)0)
                continue;
            Map* calls = new Map();
            while (i < lines.count() && !((String*)lines.get(i)).equals(String.withCString("}")))
                {
                Languages.addCalls((String*)lines.get(i), calls);
                i = i + 1;
                }
            all.set((Hashable*)n, (Object*)calls);
            }
        return all;
        }

    // Whether clang's fn (calls, callsByFunction) calls a function that
    // mine does not. A loop clang's build has moved out (`<f>$xclN`,
    // extractLoops), which the read build keeps in place, counts as the
    // calls it makes.
    static bool callsMore(String* fn, Map* mine, Map* calls, Map* seen)
        {
        Map* theirs = (Map*)calls.get((Hashable*)fn);
        if (theirs == (Map*)0 || seen.get((Hashable*)fn) != (Object*)0)
            return false;
        seen.set((Hashable*)fn, (Object*)fn);
        Array* tk = theirs.allKeys();
        for (u32 k = 0; k < tk.count(); k = k + 1)
            {
            String* c = (String*)tk.get(k);
            if (mine.get((Hashable*)c) != (Object*)0)
                continue;
            if (c.contains(String.withCString("$xcl")) && calls.get((Hashable*)c) != (Object*)0)
                {
                if (Languages.callsMore(c, mine, calls, seen))
                    return true;
                continue;
                }
            return true;
            }
        return false;
        }

    // Each `@name(` the body line l calls into calls, but an intrinsic.
    static void addCalls(String* l, Map* calls)
        {
        u32 p = Languages.byteFrom(l, (u8)'@', 0);
        while (p != String.notFound())
            {
            u32 e = p + 1;
            if (e < l.byteLength() && l.byteAt(e) == (u8)'"')
                {
                e = e + 1;
                while (e < l.byteLength() && l.byteAt(e) != (u8)'"')
                    e = e + 1;
                e = e + 1;
                }
            else
                while (e < l.byteLength() && LlvmName.isNameByte(l.byteAt(e)))
                    e = e + 1;
            if (e < l.byteLength() && l.byteAt(e) == (u8)'(')
                {
                String* n = l.substringBytes(p, e - p);
                if (!n.hasPrefix(String.withCString("@llvm.")))
                    calls.set((Hashable*)n, (Object*)n);
                }
            p = e < l.byteLength() ? Languages.byteFrom(l, (u8)'@', e) : String.notFound();
            }
        }

    // Whether every `@name` the body line l names is in clang's build: a
    // function defined or declared there, an intrinsic, or a global defined
    // there by the line the read build has.
    static bool namesAllIn(String* l, Map* cfuncs, Map* cglobs, Map* rglobs)
        {
        u32 p = Languages.byteFrom(l, (u8)'@', 0);
        while (p != String.notFound())
            {
            u32 e = p + 1;
            if (e < l.byteLength() && l.byteAt(e) == (u8)'"')
                {
                e = e + 1;
                while (e < l.byteLength() && l.byteAt(e) != (u8)'"')
                    e = e + 1;
                e = e + 1;
                }
            else
                while (e < l.byteLength() && LlvmName.isNameByte(l.byteAt(e)))
                    e = e + 1;
            String* n = l.substringBytes(p, e - p);
            if (!n.hasPrefix(String.withCString("@llvm.")) && cfuncs.get((Hashable*)n) == (Object*)0)
                {
                String* cg = (String*)cglobs.get((Hashable*)n);
                String* rg = (String*)rglobs.get((Hashable*)n);
                if (cg == (String*)0 || rg == (String*)0 || !cg.equals(rg))
                    return false;
                }
            p = e < l.byteLength() ? Languages.byteFrom(l, (u8)'@', e) : String.notFound();
            }
        return true;
        }

    // A function's quoted block labels (`"_ZNSt3__1...exit":`, from code
    // clang inlined, with `$` and the like in them) renamed plain (xcq0,
    // xcq1, ...) in its body lines [from, end), each use (`label %"..."`, a
    // phi's `%"..."`) with it: xc's own IR names a block by a plain word.
    static void plainLabels(Array* lines, u32 from, u32 end)
        {
        Map* renames = new Map();
        u32 n = 0;
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(String.withCString("\"")))
                continue;
            u32 close = Languages.byteFrom(l, (u8)'"', 1);
            if (close == String.notFound() || close + 1 >= l.byteLength() || l.byteAt(close + 1) != (u8)':')
                continue;
            String* q = l.substringBytes(0, close + 1);
            String* plain = String.withFormat("xcq%u", n);
            n = n + 1;
            renames.set((Hashable*)q, (Object*)plain);
            lines.set(i, (Object*)plain.appending(l.substringFromByte(close + 1)));
            }
        if (n == 0)
            return;
        Array* ks = renames.allKeys();
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (!l.contains(String.withCString("%\"")))
                continue;
            for (u32 k = 0; k < ks.count(); k = k + 1)
                {
                String* q = (String*)ks.get(k);
                l = l.replacing(String.withCString("%").appending(q), String.withCString("%").appending((String*)renames.get((Hashable*)q)));
                }
            lines.set(i, (Object*)l);
            }
        }

    // Each counted loop's exit test in a function's body lines [from, end)
    // in the form the outliner takes. Clang's passes end a loop counting i
    // by 1 with `icmp eq i, n` and branch to the exit on true; with n set
    // before the loop, `i == n` there is `!(i < n)`, so the test is written
    // `icmp ult` or `icmp slt` (countPred) and the branch's targets swapped
    // (`icmp ne` keeps them).
    static void counted(Array* lines, u32 from, u32 end)
        {
        u32 blockStart = from;
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() > 0 && l.byteAt(0) != (u8)' ' && l.byteAt(0) != (u8)';')
                {
                blockStart = i + 1;
                continue;
                }
            bool eq = l.contains(String.withCString(" = icmp eq i"));
            if (!eq && !l.contains(String.withCString(" = icmp ne i")))
                continue;
            String* t = l.trimmed();
            u32 sp = Languages.byteFrom(t, (u8)' ', 0);
            if (sp == String.notFound())
                continue;
            String* c = t.substringBytes(0, sp);
            // `icmp eq i64 %a, %b, !dbg !7`: the type and a, then b.
            u32 at = t.byteIndexOf(String.withCString(" icmp ")) + 9;
            Array* parts = t.substringFromByte(at).splitOnByte((u8)',');
            if (parts.count() < 2)
                continue;
            Array* ta = Languages.words(((String*)parts.get(0)).trimmed());
            String* b = ((String*)parts.get(1)).trimmed();
            if (ta.count() != 2)
                continue;
            String* ty = (String*)ta.get(0);
            String* a = (String*)ta.get(1);
            // The block's branch on c, and c used nowhere else.
            u32 brAt = String.notFound();
            for (u32 k = i + 1; k < end && brAt == String.notFound(); k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ')
                    break;
                if (m.trimmed().hasPrefix(String.withFormat("br i1 %s, label ", c.cString())))
                    brAt = k;
                }
            if (brAt == String.notFound() || Languages.uses(lines, from, end, c) != 2)
                continue;
            // a counts by 1 in this block's phi from a value made before the
            // loop; b is not made in the header. Clang's passes write `i == n`
            // for `i < n` only where the start is at most n, so the test is
            // `i <u n`.
            // Or a is that count's step (`a = add i, 1`, libstdc++'s fill
            // testing i + 1): a counts from 1, and `a == n` there is
            // `!(a <u n)` alike.
            String* iv = a;
            bool counts = Languages.countsFromZero(lines, blockStart, i, from, end, a, ty);
            if (!counts)
                {
                String* stepOf = Languages.stepSource(lines, blockStart, i, a, ty);
                counts = stepOf != (String*)0 && Languages.countsFromZero(lines, blockStart, i, from, end, stepOf, ty);
                iv = stepOf;
                }
            if (!counts || Languages.definedIn(lines, blockStart, brAt, b))
                continue;
            String* pred = Languages.countPred(lines, blockStart, i, from, end, iv, a, b, ty);
            if (pred == (String*)0)
                continue;
            lines.set(i, (Object*)l.replacing(String.withFormat(" = icmp %s %s ", eq ? "eq" : "ne", ty.cString()),
                                              String.withFormat(" = icmp %s %s ", pred.cString(), ty.cString())));
            if (eq)
                {
                String* m = (String*)lines.get(brAt);
                String* head = String.withFormat("br i1 %s, ", c.cString());
                u32 hb = m.byteIndexOf(head);
                Array* tg = m.substringFromByte(hb + head.byteLength()).splitOnByte((u8)',');
                if (tg.count() < 2)
                    continue;
                String* nm = m.substringBytes(0, hb + head.byteLength());
                nm.append(((String*)tg.get(1)).trimmed());
                nm.appendCString(", ");
                nm.append(((String*)tg.get(0)).trimmed());
                for (u32 k = 2; k < tg.count(); k = k + 1)
                    {
                    nm.appendCString(",");
                    nm.append((String*)tg.get(k));
                    }
                lines.set(brAt, (Object*)nm);
                }
            }
        }

    // The compare `i == n` is `!(i < n)` in, for the count iv (tested
    // itself, or as its step `tested = iv + 1`). Clang writes `i == n` where
    // the start is at most n in the source loop's own compare. A bound of
    // smax(m, start) is signed ("slt"), umax(m, start) unsigned ("ult").
    // Otherwise signed for a signed count, whose step is `nsw` (and not
    // `nuw`), so "slt"; unsigned
    // otherwise (a size_t count's plain or `nuw` step; clang bounds it with
    // umax where the start could pass n), so "ult". A start of a constant
    // 0 or more, or a zext, is "ult" either way (at most n, and not
    // negative). A signed count from -2 to 2 is not `i <u 3` (2026-11-26: a
    // C++ loop over b = -2..2 ran no iteration). 0 when no step is found.
    static String* countPred(Array* lines, u32 blockStart, u32 upto, u32 from, u32 end, String* iv, String* tested, String* n, String* ty)
        {
        // n = smax(m, start) / umax(m, start): clang's own bound where the
        // start could pass m, in the source compare's signedness.
        if (Languages.definedAs(lines, from, end, n, String.withFormat("tail call %s @llvm.smax.", ty.cString()))
            || Languages.definedAs(lines, from, end, n, String.withFormat("call %s @llvm.smax.", ty.cString())))
            return String.withCString("slt");
        if (Languages.definedAs(lines, from, end, n, String.withFormat("tail call %s @llvm.umax.", ty.cString()))
            || Languages.definedAs(lines, from, end, n, String.withFormat("call %s @llvm.umax.", ty.cString())))
            return String.withCString("ult");
        String* head = String.withFormat("%s = phi %s ", iv.cString(), ty.cString());
        String* start = (String*)0;
        String* inc = (String*)0;
        for (u32 i = blockStart; i < upto && start == (String*)0; i = i + 1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            if (!t.hasPrefix(head))
                continue;
            Array* ins = t.substringFromByte(head.byteLength()).splitOnByte((u8)'[');
            for (u32 k = 0; k < ins.count(); k = k + 1)
                {
                String* e = ((String*)ins.get(k)).trimmed();
                u32 comma = Languages.byteFrom(e, (u8)',', 0);
                if (e.byteLength() == 0 || comma == String.notFound())
                    continue;
                String* v = e.substringBytes(0, comma).trimmed();
                if (Languages.isIncOf(lines, from, end, v, iv, ty))
                    inc = v;
                else
                    start = v;
                }
            }
        if (start == (String*)0 || inc == (String*)0)
            return (String*)0;
        bool digits = start.byteLength() > 0;
        for (u32 k = 0; k < start.byteLength(); k = k + 1)
            if (start.byteAt(k) < (u8)'0' || start.byteAt(k) > (u8)'9')
                digits = false;
        if (digits || Languages.definedAs(lines, from, end, start, String.withCString("zext ")))
            return String.withCString("ult");
        // The step's flags: the tested value's add when it is the step.
        String* step = tested.equals(iv) ? inc : tested;
        String* addHead = step.appending(String.withCString(" = add "));
        for (u32 k = from; k < end; k = k + 1)
            {
            String* m = ((String*)lines.get(k)).trimmed();
            if (!m.hasPrefix(addHead))
                continue;
            String* r = m.substringFromByte(addHead.byteLength());
            return String.withCString(r.hasPrefix(String.withCString("nsw ")) ? "slt" : "ult");
            }
        return (String*)0;
        }

    // Whether v is made in lines [from, end) by an instruction starting
    // `op` (`v = zext ...`).
    static bool definedAs(Array* lines, u32 from, u32 end, String* v, String* op)
        {
        if (!v.hasPrefix(String.withCString("%")))
            return false;
        String* head = String.withFormat("%s = %s", v.cString(), op.cString());
        for (u32 k = from; k < end; k = k + 1)
            if (((String*)lines.get(k)).trimmed().hasPrefix(head))
                return true;
        return false;
        }

    // The count a steps (`a = add [nuw] [nsw] ty %i, 1` among lines
    // [from, upto)): %i, or 0.
    static String* stepSource(Array* lines, u32 from, u32 upto, String* a, String* ty)
        {
        String* head = a.appending(String.withCString(" = add "));
        for (u32 k = from; k < upto; k = k + 1)
            {
            String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
            if (!m.hasPrefix(head))
                continue;
            String* r = m.substringFromByte(head.byteLength());
            if (r.hasPrefix(String.withCString("nuw ")))
                r = r.substringFromByte(4);
            if (r.hasPrefix(String.withCString("nsw ")))
                r = r.substringFromByte(4);
            Array* ws = Languages.words(r.replacing(String.withCString(","), String.withCString(" ")));
            if (ws.count() != 3 || !((String*)ws.get(0)).equals(ty) || !((String*)ws.get(2)).equals(String.withCString("1")))
                return (String*)0;
            return (String*)ws.get(1);
            }
        return (String*)0;
        }

    // Loops that count with pointers (C++'s iterators, `for (p = a; p != e;
    // ++p)`) in the form the outliner takes, in a function's body lines
    // [from, end). Clang's passes leave a header
    //     %p = phi ptr [ %s, %pre ], [ %pn, %latch ]
    //     %c = icmp eq ptr %p, %e
    //     br i1 %c, label %exit, label %body
    // with %pn = getelementptr ... %p, a constant step, every load and store
    // through %p of one type T that size, and %e made before the loop. Such
    // a loop runs (e - s) / step times (C and C++ give it no other end: p
    // reaches e exactly), so it is written with a counter i from 0 to n
    // (computed in %pre) and %p = getelementptr T, ptr %s, i64 %i: an element
    // at [i]. Other pointer phis of the header that step with it by their own
    // constant are written the same way. A line that grows is several lines
    // joined by newlines.
    // In a function with handlers (ownPre), a preheader that ends in a
    // conditional branch (the exit test of the loop before, which clang's
    // build leads straight into this one's header) is not where n is made:
    // a block of its own on that edge is, so the loop before does not leave
    // n, or the pointers' last values, for the code after it.
    static void pointerLoops(Array* lines, u32 from, u32 end, Array* structs, bool ownPre)
        {
        u32 made = 0;
        u32 blockStart = from;
        String* blockName = (String*)0;
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() > 0 && l.byteAt(0) != (u8)' ' && l.byteAt(0) != (u8)';')
                {
                blockStart = i + 1;
                u32 colon = Languages.byteFrom(l, (u8)':', 0);
                blockName = colon != String.notFound() ? l.substringBytes(0, colon) : (String*)0;
                continue;
                }
            bool eq = l.contains(String.withCString(" = icmp eq ptr "));
            if (!eq && !l.contains(String.withCString(" = icmp ne ptr ")))
                continue;
            String* t = l.trimmed();
            u32 sp = Languages.byteFrom(t, (u8)' ', 0);
            String* c = t.substringBytes(0, sp);
            Array* parts = t.substringFromByte(t.byteIndexOf(String.withCString(" ptr ")) + 5).splitOnByte((u8)',');
            if (parts.count() < 2 || blockName == (String*)0)
                continue;
            String* a = ((String*)parts.get(0)).trimmed();
            String* b = ((String*)parts.get(1)).trimmed();
            u32 brAt = String.notFound();
            for (u32 k = i + 1; k < end && brAt == String.notFound(); k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ')
                    break;
                if (m.trimmed().hasPrefix(String.withFormat("br i1 %s, label ", c.cString())))
                    brAt = k;
                }
            if (brAt == String.notFound() || Languages.uses(lines, from, end, c) != 2)
                continue;
            // Which side is the header's pointer phi; the other is the end.
            PtrIv* iv = Languages.ptrIv(lines, blockStart, i, from, end, a);
            String* e = b;
            if (iv == (PtrIv*)0)
                {
                iv = Languages.ptrIv(lines, blockStart, i, from, end, b);
                e = a;
                }
            if (iv == (PtrIv*)0 || Languages.definedIn(lines, blockStart, brAt, e))
                continue;
            // Every other pointer phi of the header: one that steps too.
            Array* others = new Array();
            bool ok = true;
            for (u32 k = blockStart; k < i && ok; k = k + 1)
                {
                String* m = ((String*)lines.get(k)).trimmed();
                if (!m.contains(String.withCString(" = phi ptr ")) || m.hasPrefix(iv.name().appending(String.withCString(" "))))
                    continue;
                String* qn = m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0));
                PtrIv* q = Languages.ptrIv(lines, blockStart, i, from, end, qn);
                if (q == (PtrIv*)0 || !q.pre().equals(iv.pre()) || !q.latch().equals(iv.latch()))
                    ok = false;
                else
                    others.add((Object*)q);
                }
            if (!ok)
                continue;
            // The rewrite. Names of our own, per loop.
            String* tag = String.withFormat("%%xcpi%u", made);
            made = made + 1;
            String* idx = tag.appending(String.withCString(".i"));
            String* nxt = tag.appending(String.withCString(".next"));
            String* cnt = tag.appending(String.withCString(".n"));
            // The preheader: n = (e - s) / step, before its branch.
            u32 preBr = Languages.terminatorOf(lines, from, end, iv.pre());
            if (preBr == String.notFound())
                continue;
            String* pre = String.withFormat("  %s.s = ptrtoint ptr %s to i64\n  %s.e = ptrtoint ptr %s to i64\n  %s.d = sub i64 %s.e, %s.s\n  %s = sdiv exact i64 %s.d, %ld\n",
                                            tag.cString(), iv.start().cString(), tag.cString(), e.cString(), tag.cString(), tag.cString(), tag.cString(),
                                            cnt.cString(), tag.cString(), iv.step());
            // A pointer that steps down by S from s is element (n - i) of
            // s - n*S (its last value, normally the array's start).
            Array* allQ = new Array();
            allQ.add((Object*)iv);
            allQ.addAll(others);
            bool down = false;
            for (u32 k = 0; k < allQ.count(); k = k + 1)
                {
                PtrIv* q = (PtrIv*)allQ.get(k);
                if (q.step() >= 0)
                    continue;
                if (!down)
                    pre.appendFormat("  %s.negn = sub i64 0, %s\n", tag.cString(), cnt.cString());
                down = true;
                pre.appendFormat("  %s.b%u = getelementptr inbounds %s, ptr %s, i64 %s.negn\n", tag.cString(), k,
                                 q.elem().cString(), q.start().cString(), tag.cString());
                }
            // Each pointer's value when the loop ends, start + n*S bytes (the
            // base, for one that steps down), for a use past the exit (an
            // extracted loop handing back std::copy's end iterator, or the
            // end of a vector's elements moved on growth). In bytes, so a
            // struct element (whose literal type the reader does not take)
            // has one too.
            for (u32 k = 0; k < allQ.count(); k = k + 1)
                {
                PtrIv* q = (PtrIv*)allQ.get(k);
                pre.appendFormat("  %s.m%u = mul i64 %s, %ld\n  %s.f%u = getelementptr inbounds i8, ptr %s, i64 %s.m%u\n",
                                 tag.cString(), k, cnt.cString(), q.step(), tag.cString(), k, q.start().cString(), tag.cString(), k);
                }
            String* enter = iv.pre();
            String* preLine = (String*)lines.get(preBr);
            String* hl = blockStart > from ? (String*)lines.get(blockStart - 1) : (String*)0;
            u32 hlc = hl != (String*)0 ? Languages.byteFrom(hl, (u8)':', 0) : String.notFound();
            String* toHdr = hlc != String.notFound() ? String.withFormat("label %%%s", hl.substringBytes(0, hlc).cString()) : (String*)0;
            u32 named = 0;
            if (toHdr != (String*)0)
                {
                String* tc = toHdr.appending(String.withCString(","));
                named = (preLine.byteLength() - preLine.replacing(tc, String.withCString("")).byteLength()) / tc.byteLength();
                if (preLine.hasSuffix(toHdr))
                    named = named + 1;
                }
            if (ownPre && named == 1 && preLine.trimmed().hasPrefix(String.withCString("br i1 ")))
                {
                String* np = tag.substringFromByte(1).appending(String.withCString(".pre"));
                String* npl = String.withFormat("label %%%s", np.cString());
                String* nb = preLine.replacing(toHdr.appending(String.withCString(",")), npl.appending(String.withCString(",")));
                if (nb.hasSuffix(toHdr))
                    nb = nb.substringToByte(nb.byteLength() - toHdr.byteLength()).appending(npl);
                lines.set(preBr, (Object*)String.withFormat("%s\n%s:\n%s  br %s", nb.cString(), np.cString(), pre.cString(), toHdr.cString()));
                // The header's phis come in from it now.
                String* oldIn = enter.appending(String.withCString(" ]"));
                String* newIn = String.withFormat("%%%s ]", np.cString());
                for (u32 k = blockStart; k < i; k = k + 1)
                    {
                    String* m = (String*)lines.get(k);
                    if (m.contains(String.withCString(" = phi ")))
                        lines.set(k, (Object*)m.replacing(oldIn, newIn));
                    }
                enter = String.withFormat("%%%s", np.cString());
                }
            else
                lines.set(preBr, (Object*)pre.appending(preLine));
            // The header: the counter's phi, then each pointer as [i].
            String* hdr = String.withFormat("  %s = phi i64 [ 0, %s ], [ %s, %s ]", idx.cString(), enter.cString(), nxt.cString(), iv.latch().cString());
            // The body: the branch's target in the loop (the false one for eq).
            String* bodyLabel = Languages.branchTarget((String*)lines.get(brAt), c, eq ? 1 : 0);
            u32 bodyAt = bodyLabel != (String*)0 ? Languages.labelLine(lines, from, end, bodyLabel) : String.notFound();
            if (bodyAt == String.notFound())
                continue;
            // Past the loop (a block the body does not reach without the
            // header: the exit and every block after it), a pointer is its
            // value at the end. In the loop, and on a way out of the body
            // (a break), it is element [i], made in the body. Only the exit
            // block was renamed before, so a use further on (std::vector's
            // range constructor from reverse iterators handing its end on
            // to std::reverse) read the last element's address: one short.
            String* hdrLine = blockStart > from ? (String*)lines.get(blockStart - 1) : (String*)0;
            u32 hc = hdrLine != (String*)0 ? Languages.byteFrom(hdrLine, (u8)':', 0) : String.notFound();
            if (hc == String.notFound())
                continue;
            Map* inLoop = Languages.loopBlocks(lines, from, end, hdrLine.substringBytes(0, hc), bodyLabel);
            Map* fin = new Map();
            for (u32 k = 0; k < allQ.count(); k = k + 1)
                {
                PtrIv* q = (PtrIv*)allQ.get(k);
                fin.set((Hashable*)q.name(), (Object*)String.withFormat("%s.f%u", tag.cString(), k));
                }
            bool past = false;
            for (u32 k = from; k < end; k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ' && m.byteAt(0) != (u8)';')
                    {
                    u32 lc = Languages.byteFrom(m, (u8)':', 0);
                    past = lc != String.notFound() && inLoop.get((Hashable*)m.substringBytes(0, lc)) == (Object*)0;
                    continue;
                    }
                if (past)
                    lines.set(k, (Object*)Languages.renamed(m, fin));
                }
            Array* all = new Array();
            all.add((Object*)iv);
            all.addAll(others);
            // A struct element by a name of its own (the reader takes named
            // struct types).
            for (u32 k = 0; k < all.count(); k = k + 1)
                {
                PtrIv* q = (PtrIv*)all.get(k);
                if (!q._elem.hasPrefix(String.withCString("<{")))
                    continue;
                u32 si = String.notFound();
                for (u32 s2 = 0; s2 < structs.count() && si == String.notFound(); s2 = s2 + 1)
                    if (((String*)structs.get(s2)).equals(q._elem))
                        si = s2;
                if (si == String.notFound())
                    {
                    si = structs.count();
                    structs.add((Object*)q._elem);
                    }
                q._elem = String.withFormat("%%xcst.%u", si);
                }
            // The header's last phi, found before ours are taken out.
            u32 lastPhi = blockStart;
            for (u32 k = blockStart; k < i; k = k + 1)
                if (((String*)lines.get(k)).contains(String.withCString(" = phi ")))
                    lastPhi = k;
            for (u32 k = 0; k < all.count(); k = k + 1)
                {
                PtrIv* q = (PtrIv*)all.get(k);
                lines.set(q.line(), (Object*)String.withCString(""));
                }
            String* geps = new String();
            for (u32 k = 0; k < all.count(); k = k + 1)
                {
                PtrIv* q = (PtrIv*)all.get(k);
                // A struct: element [i] (as C's a[i]), then each field of it
                // (as C's a[i].f), the field at offset 0 being p itself.
                String* el = q._fieldLines != (Array*)0 ? q.name().appending(String.withCString(".xce")) : q.name();
                if (q.step() < 0)
                    {
                    geps.appendFormat("\n  %s.r%u = sub i64 %s, %s", tag.cString(), k, cnt.cString(), idx.cString());
                    geps.appendFormat("\n  %s = getelementptr inbounds %s, ptr %s.b%u, i64 %s.r%u", el.cString(), q.elem().cString(),
                                      tag.cString(), k, tag.cString(), k);
                    }
                else
                    geps.appendFormat("\n  %s = getelementptr inbounds %s, ptr %s, i64 %s", el.cString(), q.elem().cString(),
                                      q.start().cString(), idx.cString());
                if (q._fieldLines != (Array*)0)
                    geps.appendFormat("\n  %s = getelementptr inbounds %s, ptr %s, i32 0, i32 %ld", q.name().cString(), q.elem().cString(),
                                      el.cString(), q._field0 >= 0 ? q._field0 : (i64)0);
                for (u32 f = 0; q._fieldLines != (Array*)0 && f < q._fieldLines.count(); f = f + 1)
                    {
                    u32 fl = ((Number*)q._fieldLines.get(f)).asU32();
                    String* ft = ((String*)lines.get(fl)).trimmed();
                    String* fn = ft.substringBytes(0, Languages.byteFrom(ft, (u8)' ', 0));
                    lines.set(fl, (Object*)String.withFormat("  %s = getelementptr inbounds %s, ptr %s, i32 0, i32 %u", fn.cString(), q.elem().cString(),
                                                             el.cString(), ((Number*)q._fieldIdx.get(f)).asU32()));
                    }
                }
            // The counter's phi after the header's last phi (in its place, when
            // it was ours). Each pointer is made at the top of the body, where
            // its loads and stores are: made in the header, an unrolled body's
            // copies all read the first copy's.
            String* atPhi = (String*)lines.get(lastPhi);
            if (atPhi.byteLength() == 0)
                lines.set(lastPhi, (Object*)hdr);
            else
                lines.set(lastPhi, (Object*)atPhi.appending(String.withCString("\n")).appending(hdr));
            lines.set(bodyAt, (Object*)((String*)lines.get(bodyAt)).appending(geps));
            // The test and, for eq, the branch's targets swapped.
            lines.set(i, (Object*)String.withFormat("  %s = icmp ult i64 %s, %s", c.cString(), idx.cString(), cnt.cString()));
            if (eq)
                Languages.swapTargets(lines, brAt, c);
            // The latch: the counter's next value beside the pointer's.
            String* sl = (String*)lines.get(iv.stepLine());
            lines.set(iv.stepLine(), (Object*)sl.appending(String.withFormat("\n  %s = add nuw nsw i64 %s, 1", nxt.cString(), idx.cString())));
            }
        }


    // A byte offset from an element's address that is a whole number of
    // elements, in a function's body lines [from, end):
    //     %b = getelementptr [inbounds] T, ptr %p, i64 %x
    //     %a = getelementptr [inbounds nuw] i8, ptr %b, i64 C     ; C = k * sizeof(T)
    // is written %a = getelementptr T, ptr %p, i64 (%x + k): clang's
    // `in[i - 1]` beside `in[i]`, now an element of %p, which the outliner
    // sees as one array read near [i] (stencil's neighbours), not as a
    // pointer made in the loop.
    static void elementOffsets(Array* lines, u32 from, u32 end, String* pfx)
        {
        // A line a pass grew (several lines joined by newlines, pointerLoops'
        // body label with its GEPs) is taken line by line.
        Array* flat = new Array();
        Array* owner = new Array();
        for (u32 i = from; i < end; i = i + 1)
            {
            Array* parts = ((String*)lines.get(i)).splitOnByte((u8)10);
            for (u32 q = 0; q < parts.count(); q = q + 1)
                {
                flat.add(parts.get(q));
                owner.add((Object*)Number.with(i));
                }
            }
        Languages.elementOffsetsFlat(flat, 0, flat.count(), pfx, lines);
        u32 at = 0;
        for (u32 i = from; i < end; i = i + 1)
            {
            String* joined = new String();
            bool first = true;
            while (at < flat.count() && ((Number*)owner.get(at)).asU32() == i)
                {
                if (!first)
                    joined.appendCString("\n");
                joined.append((String*)flat.get(at));
                first = false;
                at = at + 1;
                }
            lines.set(i, (Object*)joined);
            }
        }

    // `module`: the whole text's lines, where the struct types are defined.
    static void elementOffsetsFlat(Array* lines, u32 from, u32 end, String* pfx, Array* module)
        {
        Map* elemGep = new Map();   // %b -> "T|%p|%x"
        Map* structAt = new Map();  // %b -> its line, for a struct element
        u32 made = 0;
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            String* t = Languages.withoutMeta(l.trimmed());
            u32 eq = t.byteIndexOf(String.withCString(" = getelementptr "));
            if (eq == String.notFound() || !t.hasPrefix(String.withCString("%")))
                continue;
            String* nm = t.substringBytes(0, eq);
            String* rest = t.substringFromByte(eq + 17);
            if (rest.hasPrefix(String.withCString("inbounds ")))
                rest = rest.substringFromByte(9);
            if (rest.hasPrefix(String.withCString("nuw ")))
                rest = rest.substringFromByte(4);
            Array* parts = rest.splitOnByte((u8)',');
            if (parts.count() != 3)
                continue;
            String* ty = ((String*)parts.get(0)).trimmed();
            String* base = ((String*)parts.get(1)).trimmed();
            String* ix = ((String*)parts.get(2)).trimmed();
            if (!base.hasPrefix(String.withCString("ptr %")) || !ix.hasPrefix(String.withCString("i64 ")))
                continue;
            base = base.substringFromByte(4);
            ix = ix.substringFromByte(4);
            if (!ty.equals(String.withCString("i8")))
                {
                if (Languages.sizeOf(ty) > 0 || ty.hasPrefix(String.withCString("%struct.")) || ty.hasPrefix(String.withCString("%class.")))
                    {
                    elemGep.set((Hashable*)nm, (Object*)String.withFormat("%s|%s|%s", ty.cString(), base.cString(), ix.cString()));
                    if (Languages.sizeOf(ty) == 0)
                        structAt.set((Hashable*)nm, (Object*)Number.with(i));
                    }
                continue;
                }
            String* e = (String*)elemGep.get((Hashable*)base);
            if (e == (String*)0)
                continue;
            Array* f = e.splitOnByte((u8)'|');
            String* et = (String*)f.get(0);
            i64 sz = Languages.sizeOf(et);
            bool neg = ix.hasPrefix(String.withCString("-"));
            i64 c = Languages.intOf(neg ? ix.substringFromByte(1) : ix);
            // A field of a struct element at its byte offset (`a[i].y` as
            // a[i]'s address + 4): the field of element [i].
            if (sz == 0)
                {
                i64 fk = neg ? (i64)-1 : Languages.structFieldAt(module, et, c);
                if (fk < 0)
                    continue;
                lines.set(i, (Object*)String.withFormat("  %s = getelementptr inbounds %s, ptr %s, i64 %s, i32 %ld", nm.cString(), et.cString(),
                                                        ((String*)f.get(1)).cString(), ((String*)f.get(2)).cString(), fk));
                continue;
                }
            if (sz <= 0 || c == 0 || c % sz != 0)
                continue;
            i64 k = (neg ? (i64)0 - c : c) / sz;
            // Named by the line, so the pass may run twice (each line once).
            String* tag = String.withFormat("%%%s%u", pfx.cString(), i);
            made = made + 1;
            lines.set(i, (Object*)String.withFormat("  %s = add i64 %s, %ld\n  %s = getelementptr %s, ptr %s, i64 %s",
                                                    tag.cString(), ((String*)f.get(2)).cString(), k,
                                                    nm.cString(), et.cString(), ((String*)f.get(1)).cString(), tag.cString()));
            }
        // A struct element's address used only to read or write its first
        // field (`a[i].x` as a[i]'s address): field 0 of element [i].
        Array* sk = structAt.allKeys();
        for (u32 q = 0; q < sk.count(); q = q + 1)
            {
            String* nm = (String*)sk.get(q);
            u32 at = ((Number*)structAt.get((Hashable*)nm)).asU32();
            String* t = Languages.accessType(lines, from, end, nm);
            if (t == (String*)0)
                continue;
            Array* f = ((String*)elemGep.get((Hashable*)nm)).splitOnByte((u8)'|');
            String* f0 = Languages.structFieldType(module, (String*)f.get(0), 0);
            if (f0 == (String*)0 || !f0.equals(t))
                continue;
            // Every use a load or a store through it.
            u32 acc = 0;
            String* fk = String.withFormat(", ptr %s", nm.cString());
            for (u32 k = from; k < end; k = k + 1)
                {
                String* m = (String*)lines.get(k);
                u32 fa = m.byteIndexOf(fk);
                if (fa != String.notFound() && !(fa + fk.byteLength() < m.byteLength() && LlvmName.isNameByte(m.byteAt(fa + fk.byteLength()))))
                    acc = acc + 1;
                }
            if (Languages.uses(lines, from, end, nm) != acc + 1)
                continue;
            lines.set(at, (Object*)String.withFormat("  %s = getelementptr inbounds %s, ptr %s, i64 %s, i32 0", nm.cString(),
                                                     ((String*)f.get(0)).cString(), ((String*)f.get(1)).cString(), ((String*)f.get(2)).cString()));
            }
        }

    // The type of field k of named struct type t (its line among lines), or 0.
    static String* structFieldType(Array* lines, String* t, u32 k)
        {
        String* head = t.appending(String.withCString(" = type { "));
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(head))
                continue;
            u32 close = l.byteIndexOf(String.withCString(" }"));
            if (close == String.notFound())
                return (String*)0;
            Array* fs = Languages.topLevelSplit(l.substringBytes(head.byteLength(), close - head.byteLength()));
            return k < fs.count() ? ((String*)fs.get(k)).trimmed() : (String*)0;
            }
        return (String*)0;
        }

    // The field of named struct type t (its `t = type { ... }` line among
    // lines) that starts at byte off, its fields scalars laid out naturally;
    // -1 where there is none or the type is not read.
    static i64 structFieldAt(Array* lines, String* t, i64 off)
        {
        String* head = t.appending(String.withCString(" = type { "));
        for (u32 i = 0; i < lines.count(); i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (!l.hasPrefix(head))
                continue;
            u32 close = l.byteIndexOf(String.withCString(" }"));
            if (close == String.notFound())
                return -1;
            Array* fs = Languages.topLevelSplit(l.substringBytes(head.byteLength(), close - head.byteLength()));
            i64 at = 0;
            for (u32 k = 0; k < fs.count(); k = k + 1)
                {
                i64 sz = Languages.sizeOf(((String*)fs.get(k)).trimmed());
                if (sz <= 0)
                    return -1;
                at = (at + sz - 1) / sz * sz;
                if (at == off)
                    return (i64)k;
                at = at + sz;
                }
            return -1;
            }
        return -1;
        }

    // The `%names` a line mentions, in order (each as written, with its %).
    static Array* namesIn(String* l)
        {
        Array* out = new Array();
        u32 i = 0;
        while (i < l.byteLength())
            {
            if (l.byteAt(i) != (u8)'%')
                {
                i = i + 1;
                continue;
                }
            u32 e = i + 1;
            while (e < l.byteLength() && LlvmName.isNameByte(l.byteAt(e)))
                e = e + 1;
            if (e > i + 1)
                out.add((Object*)l.substringBytes(i, e - i));
            i = e;
            }
        return out;
        }

    // A commutative binary instruction (`%x = add nsw i32 %a, %b`; add,
    // mul, and, or, xor, fadd, fmul: IEEE's a + b is b + a) with its two
    // operands in one order, so two copies that clang wrote each way round
    // read alike. Any other line as it is.
    static String* commutedInOrder(String* l)
        {
        u32 eq = l.byteIndexOf(String.withCString(" = "));
        if (eq == String.notFound())
            return l;
        String* rest = l.substringFromByte(eq + 3);
        u32 sp = Languages.byteFrom(rest, (u8)' ', 0);
        if (sp == String.notFound())
            return l;
        String* op = rest.substringBytes(0, sp);
        if (!op.equals(String.withCString("add")) && !op.equals(String.withCString("mul")) && !op.equals(String.withCString("and"))
            && !op.equals(String.withCString("or")) && !op.equals(String.withCString("xor")) && !op.equals(String.withCString("fadd"))
            && !op.equals(String.withCString("fmul")))
            return l;
        u32 comma = rest.byteIndexOf(String.withCString(", "));
        if (comma == String.notFound() || rest.byteIndexOf(String.withCString(", "), comma + 1) != String.notFound())
            return l;
        String* b = rest.substringFromByte(comma + 2);
        String* head = rest.substringBytes(0, comma);
        u32 lastSp = String.notFound();
        for (u32 k = 0; k < head.byteLength(); k = k + 1)
            if (head.byteAt(k) == (u8)' ')
                lastSp = k;
        if (lastSp == String.notFound())
            return l;
        String* a = head.substringFromByte(lastSp + 1);
        if (a.compare(b) <= (i8)0)
            return l;
        return l.substringBytes(0, eq + 3).appending(head.substringBytes(0, lastSp + 1)).appending(b)
                .appending(String.withCString(", ")).appending(a);
        }

    // A line without its metadata attachments (`, !dbg !12, !tbaa !4`).
    static String* withoutMeta(String* l)
        {
        u32 p = l.byteIndexOf(String.withCString(", !"));
        return p == String.notFound() ? l : l.substringBytes(0, p);
        }

    // `l` with each whole-name occurrence of a key of `ren` replaced by its value.
    static String* renamed(String* l, Map* ren)
        {
        String* out = new String();
        u32 i = 0;
        while (i < l.byteLength())
            {
            if (l.byteAt(i) != (u8)'%')
                {
                out.appendByte(l.byteAt(i));
                i = i + 1;
                continue;
                }
            u32 e = i + 1;
            while (e < l.byteLength() && LlvmName.isNameByte(l.byteAt(e)))
                e = e + 1;
            String* n = l.substringBytes(i, e - i);
            String* r = (String*)ren.get((Hashable*)n);
            out.append(r != (String*)0 ? r : n);
            i = e;
            }
        return out;
        }

    // A reduction unrolled by hand (libstdc++'s std::reduce and
    // std::transform_reduce: `while (last - first >= 4)` folding first[0..3]
    // into the sum one after another), in a function's body lines [from,
    // end), written back as one element a pass. The header has
    //     %p   = phi ptr [ %s, %pre ], [ %pn, %latch ]
    //     %acc = phi T   [ %init, %pre ], [ %accN, %latch ]
    //     %pi  = ptrtoint ptr %p to i64
    //     %d   = sub i64 %ei, %pi             ; %ei the end, made before
    //     %c   = icmp sgt i64 %d, K
    //     br i1 %c, label %latch, label %exit
    // and the latch loads N elements of size S at %p + k*S, steps %p by N*S,
    // and is N copies of one slice, each folding its element into the value
    // the copy before made (slice 0 into %acc). Kept: slice 0, a counter i
    // from 0 while i < (ei - s - K + S - 1) / S (the passes the unrolled loop
    // made, now one element each, until no more than K bytes are left), and
    // %p = getelementptr T, %s, i in the header, where the loop after it (the
    // rest) still finds it. The order of the folds is the same, so floats
    // give the same sum too.
    static void reroll(Array* lines, u32 from, u32 end)
        {
        u32 made = 0;
        String* hName = (String*)0;
        u32 hStart = from;
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() > 0 && l.byteAt(0) != (u8)' ' && l.byteAt(0) != (u8)';')
                {
                u32 colon = Languages.byteFrom(l, (u8)':', 0);
                hName = colon != String.notFound() ? l.substringBytes(0, colon) : (String*)0;
                hStart = i + 1;
                continue;
                }
            String* t = Languages.withoutMeta(l.trimmed());
            if (hName == (String*)0 || !t.contains(String.withCString(" = icmp sgt i64 ")))
                continue;
            // %c = icmp sgt i64 %d, K
            String* c = t.substringBytes(0, Languages.byteFrom(t, (u8)' ', 0));
            Array* cp = t.substringFromByte(t.byteIndexOf(String.withCString(" i64 ")) + 5).splitOnByte((u8)',');
            if (cp.count() != 2)
                continue;
            String* d = ((String*)cp.get(0)).trimmed();
            i64 kBytes = Languages.intOf(((String*)cp.get(1)).trimmed());
            if (kBytes <= 0)
                continue;
            // its branch, to the latch when true
            u32 brAt = String.notFound();
            for (u32 k = i + 1; k < end && brAt == String.notFound(); k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ')
                    break;
                if (m.trimmed().hasPrefix(String.withFormat("br i1 %s, label ", c.cString())))
                    brAt = k;
                }
            if (brAt == String.notFound() || Languages.uses(lines, from, end, c) != 2)
                continue;
            String* latch = Languages.branchTarget((String*)lines.get(brAt), c, 0);
            String* exitTo = Languages.branchTarget((String*)lines.get(brAt), c, 1);
            if (latch == (String*)0 || exitTo == (String*)0)
                continue;
            String* latchName = latch.hasPrefix(String.withCString("%")) ? latch.substringFromByte(1) : latch;
            // the latch as phis and branches name it
            latch = String.withFormat("%%%s", latchName.cString());
            // %d = sub i64 %ei, %pi; %pi = ptrtoint ptr %p to i64, in the header
            String* ei = (String*)0;
            String* pi = (String*)0;
            String* p = (String*)0;
            for (u32 k = hStart; k < i; k = k + 1)
                {
                String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                if (m.hasPrefix(d.appending(String.withCString(" = sub i64 "))) || m.hasPrefix(d.appending(String.withCString(" = sub nsw i64 "))))
                    {
                    Array* sp = m.substringFromByte(m.byteIndexOf(String.withCString(" i64 ")) + 5).splitOnByte((u8)',');
                    if (sp.count() == 2)
                        {
                        ei = ((String*)sp.get(0)).trimmed();
                        pi = Languages.withoutMeta(((String*)sp.get(1)).trimmed());
                        }
                    }
                }
            if (ei == (String*)0 || pi == (String*)0 || Languages.definedIn(lines, hStart, end, ei))
                continue;
            for (u32 k = hStart; k < i; k = k + 1)
                {
                String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                String* ph = pi.appending(String.withCString(" = ptrtoint ptr "));
                if (m.hasPrefix(ph))
                    {
                    String* rest = Languages.withoutMeta(m.substringFromByte(ph.byteLength()));
                    u32 sp = Languages.byteFrom(rest, (u8)' ', 0);
                    p = sp == String.notFound() ? rest : rest.substringBytes(0, sp);
                    }
                }
            if (p == (String*)0)
                continue;
            // the header's phis: %p and one accumulator, both from the latch
            u32 pLine = String.notFound();
            u32 accLine = String.notFound();
            u32 lastPhi = String.notFound();
            String* sStart = (String*)0;
            String* pre = (String*)0;
            String* pn = (String*)0;
            String* acc = (String*)0;
            String* accTy = (String*)0;
            String* accN = (String*)0;
            u32 phis = 0;
            for (u32 k = hStart; k < i; k = k + 1)
                {
                String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                if (!m.contains(String.withCString(" = phi ")))
                    continue;
                lastPhi = k;
                phis = phis + 1;
                String* nm = m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0));
                u32 at = m.byteIndexOf(String.withCString(" = phi ")) + 7;
                u32 sp1 = Languages.byteFrom(m, (u8)' ', at);
                String* ty = m.substringBytes(at, sp1 - at);
                // [ v, %b ], [ w, %latch ]
                Array* ins = m.substringFromByte(sp1).splitOnByte((u8)'[');
                String* fromPre = (String*)0;
                String* preB = (String*)0;
                String* fromLatch = (String*)0;
                u32 nin = 0;
                for (u32 q = 0; q < ins.count(); q = q + 1)
                    {
                    String* e = ((String*)ins.get(q)).trimmed();
                    if (e.byteLength() == 0)
                        continue;
                    nin = nin + 1;
                    u32 close = Languages.byteFrom(e, (u8)']', 0);
                    if (close == String.notFound())
                        continue;
                    Array* vb = e.substringBytes(0, close).splitOnByte((u8)',');
                    if (vb.count() != 2)
                        continue;
                    String* v = ((String*)vb.get(0)).trimmed();
                    String* b = ((String*)vb.get(1)).trimmed();
                    if (b.equals(latch))
                        fromLatch = v;
                    else
                        {
                        fromPre = v;
                        preB = b;
                        }
                    }
                if (nin != 2 || fromLatch == (String*)0 || fromPre == (String*)0)
                    {
                    phis = 99;
                    continue;
                    }
                if (nm.equals(p) && ty.equals(String.withCString("ptr")))
                    {
                    pLine = k;
                    sStart = fromPre;
                    pre = preB;
                    pn = fromLatch;
                    }
                else if (acc == (String*)0)
                    {
                    accLine = k;
                    acc = nm;
                    accTy = ty;
                    accN = fromLatch;
                    }
                else
                    phis = 99;
                }
            if (pLine == String.notFound() || accLine == String.notFound() || phis != 2)
                continue;
            // the latch: its lines [lStart, lBr)
            u32 lLabel = Languages.labelLine(lines, from, end, latchName);
            if (lLabel == String.notFound())
                continue;
            u32 lStart = lLabel + 1;
            u32 lBr = String.notFound();
            for (u32 k = lStart; k < end; k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ')
                    break;
                if (m.trimmed().hasPrefix(String.withCString("br ")))
                    {
                    lBr = k;
                    break;
                    }
                }
            if (lBr == String.notFound() || !Languages.withoutMeta(((String*)lines.get(lBr)).trimmed()).equals(String.withFormat("br label %%%s", hName.cString())))
                continue;
            // Each latch line's slice: an address %p + k*S is slice k; the
            // step is none (-2); a line takes the highest slice it uses.
            Map* slice = new Map();
            Map* offs = new Map();      // address -> k
            i64 elemSize = 0;
            String* elemTy = (String*)0;
            i64 stepBytes = 0;
            bool ok = true;
            Array* body = new Array();  // line indices that compute
            for (u32 k = lStart; k < lBr && ok; k = k + 1)
                {
                String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                if (m.byteLength() == 0 || m.hasPrefix(String.withCString("#dbg_")) || m.hasPrefix(String.withCString("call void @llvm.dbg.")))
                    continue;
                if (!m.hasPrefix(String.withCString("%")) || m.contains(String.withCString(" store ")) || m.hasPrefix(String.withCString("store "))
                    || m.contains(String.withCString(" call ")) || m.contains(String.withCString(" invoke ")))
                    {
                    ok = false;
                    continue;
                    }
                String* nm = m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0));
                String* gh = String.withFormat("%s = getelementptr inbounds nuw i8, ptr %s, i64 ", nm.cString(), p.cString());
                String* gh2 = String.withFormat("%s = getelementptr inbounds i8, ptr %s, i64 ", nm.cString(), p.cString());
                if (m.hasPrefix(gh) || m.hasPrefix(gh2))
                    {
                    i64 off = Languages.intOf(m.substringFromByte(m.hasPrefix(gh) ? gh.byteLength() : gh2.byteLength()));
                    offs.set((Hashable*)nm, (Object*)Number.withI64(off));
                    continue;
                    }
                body.add((Object*)Number.withU32(k));
                }
            if (!ok || body.count() == 0)
                continue;
            // loads: through %p or an address, all one type
            u32 nLoads = 0;
            for (u32 b = 0; b < body.count() && ok; b = b + 1)
                {
                String* m = Languages.withoutMeta(((String*)lines.get(((Number*)body.get(b)).asU32())).trimmed());
                u32 lp = m.byteIndexOf(String.withCString(" = load "));
                if (lp == String.notFound())
                    continue;
                String* rest = m.substringFromByte(lp + 8);
                String* ty = rest.substringBytes(0, Languages.byteFrom(rest, (u8)',', 0));
                Array* ws = rest.splitOnByte((u8)',');
                String* addr = ws.count() > 1 ? ((String*)ws.get(1)).trimmed() : (String*)0;
                if (addr == (String*)0 || !addr.hasPrefix(String.withCString("ptr ")))
                    {
                    ok = false;
                    continue;
                    }
                addr = addr.substringFromByte(4);
                if (elemTy == (String*)0)
                    elemTy = ty;
                else if (!elemTy.equals(ty))
                    ok = false;
                if (!addr.equals(p) && offs.get((Hashable*)addr) == (Object*)0)
                    ok = false;
                nLoads = nLoads + 1;
                }
            if (!ok || elemTy == (String*)0)
                continue;
            elemSize = Languages.sizeOf(elemTy);
            Object* pnOff = offs.get((Hashable*)pn);
            if (elemSize <= 0 || pnOff == (Object*)0 || nLoads < 2)
                continue;
            stepBytes = ((Number*)pnOff).asI64();
            i64 n = stepBytes / elemSize;
            if (n != (i64)nLoads || stepBytes != n * elemSize || kBytes % elemSize != 0)
                continue;
            // addresses: exactly 1..n-1 times S
            Array* addrs = offs.allKeys();
            for (u32 q = 0; q < addrs.count() && ok; q = q + 1)
                {
                String* an = (String*)addrs.get(q);
                if (an.equals(pn))
                    continue;
                i64 o = ((Number*)offs.get((Hashable*)an)).asI64();
                if (o <= 0 || o >= stepBytes || o % elemSize != 0)
                    ok = false;
                else
                    slice.set((Hashable*)an, (Object*)Number.withI64(o / elemSize));
                }
            if (!ok)
                continue;
            slice.set((Hashable*)p, (Object*)Number.withI64(0));
            // each computing line's slice; the carry into each slice
            Map* sliceOfLine = new Map();
            for (u32 b = 0; b < body.count() && ok; b = b + 1)
                {
                u32 k = ((Number*)body.get(b)).asU32();
                String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                String* nm = m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0));
                Array* ns = Languages.namesIn(m.substringFromByte(nm.byteLength()));
                i64 sl = (i64)-1;
                for (u32 q = 0; q < ns.count(); q = q + 1)
                    {
                    Object* so = slice.get((Hashable*)ns.get(q));
                    if (so != (Object*)0 && ((Number*)so).asI64() > sl)
                        sl = ((Number*)so).asI64();
                    if (((String*)ns.get(q)).equals(acc) && sl < (i64)0)
                        sl = 0;
                    }
                if (sl < (i64)0)
                    {
                    ok = false;     // a loop-invariant line in the latch: not this shape
                    continue;
                    }
                slice.set((Hashable*)nm, (Object*)Number.withI64(sl));
                sliceOfLine.set((Hashable*)Number.withU32(k), (Object*)Number.withI64(sl));
                }
            if (!ok)
                continue;
            // per slice: its lines, its carry-in (acc for 0, the previous
            // slice's carry-out), the carry-out (the one line using carry-in)
            Array* carryOut = new Array();
            Array* canon = new Array();
            String* carryIn = acc;
            for (i64 s = 0; s < n && ok; s = s + 1)
                {
                Map* ren = new Map();
                ren.set((Hashable*)carryIn, (Object*)String.withCString("%CARRY"));
                u32 vn = 0;
                String* text = new String();
                String* out = (String*)0;
                for (u32 b = 0; b < body.count(); b = b + 1)
                    {
                    u32 k = ((Number*)body.get(b)).asU32();
                    if (((Number*)sliceOfLine.get((Hashable*)Number.withU32(k))).asI64() != s)
                        continue;
                    String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                    String* nm = m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0));
                    Array* ns = Languages.namesIn(m.substringFromByte(nm.byteLength()));
                    for (u32 q = 0; q < ns.count(); q = q + 1)
                        {
                        String* x = (String*)ns.get(q);
                        if (x.equals(carryIn))
                            out = nm;
                        // an address of this slice reads as %Q; any other
                        // name of the latch must be this slice's own
                        Object* so = slice.get((Hashable*)x);
                        if (so != (Object*)0 && ren.get((Hashable*)x) == (Object*)0)
                            {
                            if ((x.equals(p) || offs.get((Hashable*)x) != (Object*)0) && ((Number*)so).asI64() == s)
                                ren.set((Hashable*)x, (Object*)String.withCString("%Q"));
                            else
                                ok = false;
                            }
                        }
                    ren.set((Hashable*)nm, (Object*)String.withFormat("%%v%u", vn));
                    vn = vn + 1;
                    text.append(Languages.commutedInOrder(Languages.renamed(m, ren)));
                    text.appendCString("\n");
                    }
                if (out == (String*)0)
                    ok = false;
                else
                    {
                    carryOut.add((Object*)out);
                    carryIn = out;
                    }
                canon.add((Object*)text);
                }
            if (!ok || !carryIn.equals(accN))
                continue;
            for (u32 q = 1; q < canon.count() && ok; q = q + 1)
                if (!((String*)canon.get(q)).equals((String*)canon.get(0)))
                    ok = false;
            // nothing of a slice used after the loop but the last carry
            for (u32 b = 0; b < body.count() && ok; b = b + 1)
                {
                u32 k = ((Number*)body.get(b)).asU32();
                String* m = ((String*)lines.get(k)).trimmed();
                String* nm = m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0));
                if (nm.equals(accN))
                    continue;
                if (Languages.uses(lines, from, end, nm) != Languages.uses(lines, lStart, lBr, nm))
                    ok = false;
                }
            if (!ok)
                continue;
            u32 preBr = Languages.terminatorOf(lines, from, end, pre);
            if (preBr == String.notFound())
                continue;
            // The rewrite.
            String* tag = String.withFormat("%%xrr%u", made);
            made = made + 1;
            String* ix = tag.appending(String.withCString(".i"));
            String* cnt = tag.appending(String.withCString(".n"));
            String* nxt = tag.appending(String.withCString(".next"));
            String* pe = tag.appending(String.withCString(".pe"));
            String* exitBlock = String.withFormat("%s.exit", tag.substringFromByte(1).cString());
            String* preCode = String.withFormat("  %s.s = ptrtoint ptr %s to i64\n  %s.d = sub i64 %s, %s.s\n  %s.t = add i64 %s.d, %ld\n  %s = sdiv i64 %s.t, %ld\n",
                                                tag.cString(), sStart.cString(), tag.cString(), ei.cString(), tag.cString(),
                                                tag.cString(), tag.cString(), elemSize - (i64)1 - kBytes,
                                                cnt.cString(), tag.cString(), elemSize);
            preCode.append(String.withFormat("  %s.pos = icmp sgt i64 %s, 0\n  %s.m = select i1 %s.pos, i64 %s, i64 0\n",
                                             tag.cString(), cnt.cString(), tag.cString(), tag.cString(), cnt.cString()));
            preCode.append(String.withFormat("  %s = getelementptr inbounds %s, ptr %s, i64 %s.m\n",
                                             pe.cString(), elemTy.cString(), sStart.cString(), tag.cString()));
            lines.set(preBr, (Object*)preCode.appending((String*)lines.get(preBr)));
            // After the loop %p is pe (the loop leaves when i reaches
            // max(n, 0)): every use outside it reads pe, made before it.
            Map* toPe = new Map();
            toPe.set((Hashable*)p, (Object*)pe);
            for (u32 k = from; k < end; k = k + 1)
                {
                if ((k >= hStart && k <= brAt) || (k >= lStart && k <= lBr))
                    continue;
                String* m = (String*)lines.get(k);
                if (Languages.uses(lines, k, k + 1, p) > 0)
                    lines.set(k, (Object*)Languages.renamed(m, toPe));
                }
            // The exit through a block of its own, where what follows the
            // loop can put what it computes first (outside the loop).
            String* brLine = (String*)lines.get(brAt);
            lines.set(brAt, (Object*)brLine.replacing(String.withFormat("label %%%s", exitTo.cString()), String.withFormat("label %%%s", exitBlock.cString())));
            u32 xLabel = Languages.labelLine(lines, from, end, exitTo);
            for (u32 k = xLabel + 1; xLabel != String.notFound() && k < end; k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ')
                    break;
                if (m.contains(String.withCString(" = phi ")))
                    lines.set(k, (Object*)m.replacing(String.withFormat(", %%%s ]", hName.cString()), String.withFormat(", %%%s ]", exitBlock.cString())));
                }
            String* preLabel = pre;
            lines.set(pLine, (Object*)String.withFormat("  %s = phi i64 [ 0, %s ], [ %s, %s ]", ix.cString(), preLabel.cString(), nxt.cString(), latch.cString()));
            String* accLineText = (String*)lines.get(accLine);
            lines.set(accLine, (Object*)accLineText.replacing(String.withFormat("[ %s, %s ]", accN.cString(), latch.cString()),
                                                               String.withFormat("[ %s, %s ]", ((String*)carryOut.get(0)).cString(), latch.cString())));
            // %p at the top of the latch, where its loads are (made in the
            // header, xcc's unroller trips on it); the header's distance,
            // which only the old test read, goes.
            lines.set(lLabel, (Object*)((String*)lines.get(lLabel)).appending(
                String.withFormat("\n  %s = getelementptr inbounds %s, ptr %s, i64 %s", p.cString(), elemTy.cString(), sStart.cString(), ix.cString())));
            lines.set(i, (Object*)String.withFormat("  %s = icmp slt i64 %s, %s", c.cString(), ix.cString(), cnt.cString()));
            for (u32 k = hStart; k < i; k = k + 1)
                {
                String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                if (m.hasPrefix(d.appending(String.withCString(" = "))) && Languages.uses(lines, from, end, d) == 1)
                    lines.set(k, (Object*)String.withCString(""));
                }
            for (u32 k = hStart; k < i; k = k + 1)
                {
                String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                if (m.hasPrefix(pi.appending(String.withCString(" = "))) && Languages.uses(lines, from, end, pi) == 1)
                    lines.set(k, (Object*)String.withCString(""));
                }
            for (u32 k = lStart; k < lBr; k = k + 1)
                {
                String* m = Languages.withoutMeta(((String*)lines.get(k)).trimmed());
                if (m.byteLength() == 0)
                    continue;
                String* nm = m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0));
                Object* so = sliceOfLine.get((Hashable*)Number.withU32(k));
                bool keep = so != (Object*)0 && ((Number*)so).asI64() == (i64)0;
                if (!keep)
                    lines.set(k, (Object*)String.withCString(""));
                }
            lines.set(lBr, (Object*)String.withFormat("  %s = add nuw nsw i64 %s, 1\n", nxt.cString(), ix.cString()).appending((String*)lines.get(lBr))
                                     .appending(String.withFormat("\n%s:\n  br label %%%s", exitBlock.cString(), exitTo.cString())));
            }
        }

    // Loops that count down to 0 while pointers step up (libc++'s fill_n,
    // copy_n and the like: `for (; n > 0; --n, ++p)`), in a function's body
    // lines [from, end): the header has
    //     %n = phi i64 [ %n0, %pre ], [ %dec, %latch ]
    //     %c = icmp sgt i64 %n, 0
    //     br i1 %c, label %body, label %exit
    // with %dec = add nsw i64 %n, -1 and n used by nothing else, and every
    // other phi of the header a pointer that steps by the size of what is
    // loaded and stored through it. Such a loop runs max(n0, 0) times: it is
    // written with a counter i from 0, the test `i < n0` (signed), and each
    // pointer as `getelementptr T, ptr %s, i64 %i` at the top of the body.
    static void downCounts(Array* lines, u32 from, u32 end)
        {
        u32 made = 0;
        u32 blockStart = from;
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() > 0 && l.byteAt(0) != (u8)' ' && l.byteAt(0) != (u8)';')
                {
                blockStart = i + 1;
                continue;
                }
            if (!l.contains(String.withCString(" = icmp sgt i64 ")))
                continue;
            String* t = l.trimmed();
            String* c = t.substringBytes(0, Languages.byteFrom(t, (u8)' ', 0));
            Array* parts = t.substringFromByte(t.byteIndexOf(String.withCString(" i64 ")) + 5).splitOnByte((u8)',');
            if (parts.count() < 2 || !((String*)parts.get(1)).trimmed().equals(String.withCString("0")))
                continue;
            String* n = ((String*)parts.get(0)).trimmed();
            u32 brAt = String.notFound();
            for (u32 k = i + 1; k < end && brAt == String.notFound(); k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ')
                    break;
                if (m.trimmed().hasPrefix(String.withFormat("br i1 %s, label ", c.cString())))
                    brAt = k;
                }
            if (brAt == String.notFound() || Languages.uses(lines, from, end, c) != 2 || Languages.uses(lines, from, end, n) != 3)
                continue;
            // n's phi: [ n0, pre ], [ dec, latch ], and dec = add nsw i64 n, -1.
            u32 nAt = String.notFound();
            String* n0 = (String*)0;
            String* pre = (String*)0;
            String* dec = (String*)0;
            String* latch = (String*)0;
            String* head = n.appending(String.withCString(" = phi i64 "));
            for (u32 k = blockStart; k < i; k = k + 1)
                {
                String* m = ((String*)lines.get(k)).trimmed();
                if (!m.hasPrefix(head))
                    continue;
                Array* ins = m.substringFromByte(head.byteLength()).splitOnByte((u8)'[');
                for (u32 q = 0; q < ins.count(); q = q + 1)
                    {
                    String* e = ((String*)ins.get(q)).trimmed();
                    u32 close = Languages.byteFrom(e, (u8)']', 0);
                    if (e.byteLength() == 0 || close == String.notFound())
                        continue;
                    Array* vb = e.substringBytes(0, close).splitOnByte((u8)',');
                    if (vb.count() != 2)
                        continue;
                    String* v = ((String*)vb.get(0)).trimmed();
                    String* b = ((String*)vb.get(1)).trimmed();
                    if (Languages.isDecOf(lines, from, end, v, n))
                        {
                        dec = v;
                        latch = b;
                        }
                    else
                        {
                        n0 = v;
                        pre = b;
                        }
                    }
                nAt = k;
                }
            if (nAt == String.notFound() || n0 == (String*)0 || dec == (String*)0 || Languages.uses(lines, from, end, dec) != 2)
                continue;
            // Every other phi of the header: a pointer that steps.
            Array* ivs = new Array();
            bool ok = true;
            for (u32 k = blockStart; k < i && ok; k = k + 1)
                {
                String* m = ((String*)lines.get(k)).trimmed();
                if (k == nAt || !m.contains(String.withCString(" = phi ")))
                    continue;
                if (!m.contains(String.withCString(" = phi ptr ")))
                    {
                    ok = false;
                    continue;
                    }
                PtrIv* q = Languages.ptrIv(lines, blockStart, i, from, end, m.substringBytes(0, Languages.byteFrom(m, (u8)' ', 0)));
                if (q == (PtrIv*)0 || !q.pre().equals(pre) || !q.latch().equals(latch))
                    ok = false;
                else
                    ivs.add((Object*)q);
                }
            if (!ok || ivs.count() == 0)
                continue;
            String* bodyLabel = Languages.branchTarget((String*)lines.get(brAt), c, 0);
            u32 bodyAt = bodyLabel != (String*)0 ? Languages.labelLine(lines, from, end, bodyLabel) : String.notFound();
            if (bodyAt == String.notFound())
                continue;
            String* idx = String.withFormat("%%xcdn%u.i", made);
            String* nxt = String.withFormat("%%xcdn%u.next", made);
            made = made + 1;
            // The counter in n's place; n's step gone with it.
            lines.set(nAt, (Object*)String.withFormat("  %s = phi i64 [ 0, %s ], [ %s, %s ]", idx.cString(), pre.cString(), nxt.cString(), latch.cString()));
            for (u32 k = from; k < end; k = k + 1)
                if (((String*)lines.get(k)).trimmed().hasPrefix(dec.appending(String.withCString(" = "))))
                    lines.set(k, (Object*)String.withFormat("  %s = add nuw nsw i64 %s, 1", nxt.cString(), idx.cString()));
            String* geps = new String();
            for (u32 k = 0; k < ivs.count(); k = k + 1)
                {
                PtrIv* q = (PtrIv*)ivs.get(k);
                lines.set(q.line(), (Object*)String.withCString(""));
                geps.appendFormat("\n  %s = getelementptr inbounds %s, ptr %s, i64 %s", q.name().cString(), q.elem().cString(),
                                  q.start().cString(), idx.cString());
                }
            lines.set(bodyAt, (Object*)((String*)lines.get(bodyAt)).appending(geps));
            lines.set(i, (Object*)String.withFormat("  %s = icmp slt i64 %s, %s", c.cString(), idx.cString(), n0.cString()));
            }
        }

    // Whether line-defined value v is `add nsw i64 n, -1` (or `add i64`).
    static bool isDecOf(Array* lines, u32 from, u32 end, String* v, String* n)
        {
        String* head = v.appending(String.withCString(" = add "));
        String* tail = String.withFormat("i64 %s, -1", n.cString());
        for (u32 k = from; k < end; k = k + 1)
            {
            String* m = ((String*)lines.get(k)).trimmed();
            if (!m.hasPrefix(head))
                continue;
            u32 p = m.byteIndexOf(tail);
            if (p == String.notFound())
                return false;
            u32 e = p + tail.byteLength();
            return e == m.byteLength() || m.byteAt(e) == (u8)',';
            }
        return false;
        }

    // Target w (0 or 1) of `br i1 c, label %a, label %b`, without its `%`; or 0.
    static String* branchTarget(String* m, String* c, u32 w)
        {
        String* head = String.withFormat("br i1 %s, ", c.cString());
        u32 hb = m.byteIndexOf(head);
        if (hb == String.notFound())
            return (String*)0;
        Array* tg = m.substringFromByte(hb + head.byteLength()).splitOnByte((u8)',');
        if (tg.count() < 2)
            return (String*)0;
        String* t = ((String*)tg.get(w)).trimmed();
        if (!t.hasPrefix(String.withCString("label %")))
            return (String*)0;
        return t.substringFromByte(7);
        }

    // The blocks of a loop in [from, end): its header and every block the
    // body (label `body`) reaches without passing through the header, as a
    // set of labels (without `%`). Successors are a terminator's `label %x`
    // words (br, switch, an invoke's `to label`).
    static Map* loopBlocks(Array* lines, u32 from, u32 end, String* header, String* body)
        {
        Map* seen = new Map();
        seen.set((Hashable*)header, (Object*)Number.with(1));
        Array* work = new Array();
        work.add((Object*)body);
        while (work.count() > 0)
            {
            String* b = (String*)work.last();
            work.removeLast();
            if (seen.get((Hashable*)b) != (Object*)0)
                continue;
            seen.set((Hashable*)b, (Object*)Number.with(1));
            u32 at = Languages.labelLine(lines, from, end, b);
            if (at == String.notFound())
                continue;
            for (u32 k = at + 1; k < end; k = k + 1)
                {
                String* m = (String*)lines.get(k);
                if (m.byteLength() > 0 && m.byteAt(0) != (u8)' ' && m.byteAt(0) != (u8)';')
                    break;
                u32 q = 0;
                while (true)
                    {
                    u32 lp = m.byteIndexOf(String.withCString("label %"), q);
                    if (lp == String.notFound())
                        break;
                    u32 s0 = lp + 7;
                    u32 e = s0;
                    while (e < m.byteLength() && LlvmName.isNameByte(m.byteAt(e)))
                        e = e + 1;
                    work.add((Object*)m.substringBytes(s0, e - s0));
                    q = e;
                    }
                }
            }
        return seen;
        }

    // The line of the label `name:` in [from, end), or notFound.
    static u32 labelLine(Array* lines, u32 from, u32 end, String* name)
        {
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.hasPrefix(name) && l.byteLength() > name.byteLength() && l.byteAt(name.byteLength()) == (u8)':')
                return i;
            }
        return String.notFound();
        }

    // The `br i1 c, label %a, label %b` at line k as `br i1 c, label %b, label %a`.
    static void swapTargets(Array* lines, u32 k, String* c)
        {
        String* m = (String*)lines.get(k);
        String* head = String.withFormat("br i1 %s, ", c.cString());
        u32 hb = m.byteIndexOf(head);
        Array* tg = m.substringFromByte(hb + head.byteLength()).splitOnByte((u8)',');
        if (tg.count() < 2)
            return;
        String* nm = m.substringBytes(0, hb + head.byteLength());
        nm.append(((String*)tg.get(1)).trimmed());
        nm.appendCString(", ");
        nm.append(((String*)tg.get(0)).trimmed());
        for (u32 j = 2; j < tg.count(); j = j + 1)
            {
            nm.appendCString(",");
            nm.append((String*)tg.get(j));
            }
        lines.set(k, (Object*)nm);
        }

    // The line of block `name`'s terminator (`  br ...`), or notFound.
    static u32 terminatorOf(Array* lines, u32 from, u32 end, String* name)
        {
        String* label = name.hasPrefix(String.withCString("%")) ? name.substringFromByte(1) : name;
        bool inside = false;
        u32 last = String.notFound();
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            if (l.byteLength() > 0 && l.byteAt(0) != (u8)' ' && l.byteAt(0) != (u8)';')
                {
                if (inside)
                    return last;
                u32 colon = Languages.byteFrom(l, (u8)':', 0);
                inside = colon != String.notFound() && l.substringBytes(0, colon).equals(label);
                continue;
                }
            if (inside && l.trimmed().hasPrefix(String.withCString("br ")))
                last = i;
            }
        return inside ? last : String.notFound();
        }

    // The pointer phi `name` of the header (lines [blockStart, upto)), with
    // two incomings, a step by a constant in the function and every load and
    // store through it of one type that size; or 0.
    static PtrIv* ptrIv(Array* lines, u32 blockStart, u32 upto, u32 from, u32 end, String* name)
        {
        String* head = name.appending(String.withCString(" = phi ptr "));
        for (u32 i = blockStart; i < upto; i = i + 1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            if (!t.hasPrefix(head))
                continue;
            Array* ins = t.substringFromByte(head.byteLength()).splitOnByte((u8)'[');
            Array* vals = new Array();
            Array* from2 = new Array();
            for (u32 k = 0; k < ins.count(); k = k + 1)
                {
                String* e = ((String*)ins.get(k)).trimmed();
                if (e.byteLength() == 0)
                    continue;
                u32 close = Languages.byteFrom(e, (u8)']', 0);
                if (close == String.notFound())
                    return (PtrIv*)0;
                Array* vb = e.substringBytes(0, close).splitOnByte((u8)',');
                if (vb.count() != 2)
                    return (PtrIv*)0;
                vals.add((Object*)((String*)vb.get(0)).trimmed());
                from2.add((Object*)((String*)vb.get(1)).trimmed());
                }
            if (vals.count() != 2)
                return (PtrIv*)0;
            // Which incoming steps: `%pn = getelementptr inbounds T, ptr name, i64 K`.
            for (u32 w = 0; w < 2; w = w + 1)
                {
                String* pn = (String*)vals.get(w);
                u32 sl = String.notFound();
                i64 step = 0;
                String* gh = pn.appending(String.withCString(" = getelementptr "));
                for (u32 k = from; k < end; k = k + 1)
                    {
                    String* m = ((String*)lines.get(k)).trimmed();
                    if (!m.hasPrefix(gh))
                        continue;
                    // `inbounds`, `nuw` and `nusw` say nothing to the count.
                    String* gr = m.substringFromByte(gh.byteLength());
                    for (u32 f = 0; f < 3; f = f + 1)
                        {
                        if (gr.hasPrefix(String.withCString("inbounds ")))
                            gr = gr.substringFromByte(9);
                        else if (gr.hasPrefix(String.withCString("nuw ")))
                            gr = gr.substringFromByte(4);
                        else if (gr.hasPrefix(String.withCString("nusw ")))
                            gr = gr.substringFromByte(5);
                        }
                    Array* gp = gr.splitOnByte((u8)',');
                    if (gp.count() < 3)
                        break;
                    String* gt = ((String*)gp.get(0)).trimmed();
                    if (gt.hasPrefix(String.withCString("nuw ")))
                        gt = gt.substringFromByte(4);
                    if (!((String*)gp.get(1)).trimmed().equals(String.withFormat("ptr %s", name.cString())))
                        break;
                    Array* kw = Languages.words(((String*)gp.get(2)).trimmed());
                    if (kw.count() != 2)
                        break;
                    String* kws = (String*)kw.get(1);
                    i64 kk = kws.hasPrefix(String.withCString("-")) ? (i64)0 - Languages.intOf(kws.substringFromByte(1)) : Languages.intOf(kws);
                    i64 sz = Languages.sizeOf(gt);
                    // A step down (a reverse iterator's -8) as well as up.
                    if (kk == 0 || sz <= 0)
                        break;
                    step = kk * sz;
                    sl = k;
                    break;
                    }
                if (sl == String.notFound())
                    continue;
                i64 ab = step < 0 ? (i64)0 - step : step;
                String* elem = Languages.accessType(lines, from, end, name);
                // A reverse iterator reads through its stepped value (`*(p -
                // 1)`, the step itself): that value's accesses give the type.
                if (elem == (String*)0)
                    elem = Languages.accessType(lines, from, end, pn);
                PtrIv* r = new PtrIv();
                r._field0 = -1;
                if ((elem == (String*)0 || Languages.sizeOf(elem) != ab) && step < 0)
                    return (PtrIv*)0;
                if (elem == (String*)0 || Languages.sizeOf(elem) != ab)
                    {
                    // A struct's fields, each read or written at its byte
                    // offset (an iterator over a vector of structs).
                    elem = Languages.structThrough(lines, from, end, name, step, sl, r);
                    if (elem == (String*)0)
                        return (PtrIv*)0;
                    }
                r._name = name;
                r._start = (String*)vals.get(1 - w);
                r._pre = (String*)from2.get(1 - w);
                r._latch = (String*)from2.get(w);
                r._step = step;
                r._stepLine = sl;
                r._line = i;
                r._elem = elem;
                return r;
                }
            return (PtrIv*)0;
            }
        return (PtrIv*)0;
        }

    // The packed struct, `step` bytes, whose fields a loop reads and writes
    // through p: each `load T, ptr p` / `store T v, ptr p` (offset 0) or
    // through `%f = getelementptr [inbounds] i8, ptr p, i64 C` used only by
    // loads and stores of one scalar type; padding as [k x i8]. p is used
    // otherwise only by its phi, its step (line sl) and the test. The field
    // lines and indices go into r; 0 where the accesses are no such struct.
    static String* structThrough(Array* lines, u32 from, u32 end, String* p, i64 step, u32 sl, PtrIv* r)
        {
        if (step <= 0 || step > 256)
            return (String*)0;
        Array* offs = new Array();      // Number@ (i64): a field's offset
        Array* tys = new Array();       // String@: its type
        Array* fLines = new Array();    // Number@: field-address lines
        Array* fOffs = new Array();     // Number@: their offsets
        u32 accesses = 0;
        bool direct = false;
        String* lk = String.withFormat(", ptr %s", p.cString());
        for (u32 i = from; i < end; i = i + 1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            u32 at = t.byteIndexOf(lk);
            if (at == String.notFound() || i == sl)
                continue;
            u32 e = at + lk.byteLength();
            if (e < t.byteLength() && LlvmName.isNameByte(t.byteAt(e)))
                continue;
            accesses = accesses + 1;
            String* one = (String*)0;
            i64 off = 0;
            u32 ld = t.byteIndexOf(String.withCString(" = load "));
            u32 gp = t.byteIndexOf(String.withCString(" = getelementptr "));
            if (ld != String.notFound() && ld < at)
                {
                one = (String*)Languages.words(t.substringBytes(ld + 8, at - ld - 8).trimmed()).get(0);
                direct = true;
                }
            else if (t.hasPrefix(String.withCString("store ")))
                {
                one = (String*)Languages.words(t.substringFromByte(6)).get(0);
                direct = true;
                }
            else if (gp != String.notFound() && gp < at)
                {
                String* g = t.substringBytes(gp + 17, at - gp - 17).trimmed();
                if (g.hasPrefix(String.withCString("inbounds ")))
                    g = g.substringFromByte(9);
                if (g.hasPrefix(String.withCString("nuw ")))
                    g = g.substringFromByte(4);
                if (!g.equals(String.withCString("i8")))
                    return (String*)0;
                Array* rest = t.substringFromByte(e).splitOnByte((u8)',');
                if (rest.count() < 2)
                    return (String*)0;
                Array* kw = Languages.words(((String*)rest.get(1)).trimmed());
                if (kw.count() != 2 || !((String*)kw.get(0)).equals(String.withCString("i64")))
                    return (String*)0;
                off = Languages.intOf((String*)kw.get(1));
                if (off <= 0 || off >= step)
                    return (String*)0;
                String* fname = t.substringBytes(0, Languages.byteFrom(t, (u8)' ', 0));
                one = Languages.accessType(lines, from, end, fname);
                // The field's address is used only by its loads and stores.
                u32 acc = 0;
                String* fk = String.withFormat(", ptr %s", fname.cString());
                for (u32 k = from; k < end; k = k + 1)
                    {
                    String* m = (String*)lines.get(k);
                    u32 fa = m.byteIndexOf(fk);
                    if (fa != String.notFound() && !(fa + fk.byteLength() < m.byteLength() && LlvmName.isNameByte(m.byteAt(fa + fk.byteLength()))))
                        acc = acc + 1;
                    }
                if (one == (String*)0 || Languages.uses(lines, from, end, fname) != acc + 1)
                    return (String*)0;
                fLines.add((Object*)Number.with(i));
                fOffs.add((Object*)Number.withI64(off));
                }
            else
                return (String*)0;
            i64 sz = Languages.sizeOf(one);
            if (sz <= 0 || off + sz > step || off % sz != 0)
                return (String*)0;
            // One type per offset; fields apart.
            bool have = false;
            for (u32 k = 0; k < offs.count(); k = k + 1)
                {
                i64 o2 = ((Number*)offs.get(k)).asI64();
                String* t2 = (String*)tys.get(k);
                if (o2 == off)
                    {
                    if (!t2.equals(one))
                        return (String*)0;
                    have = true;
                    }
                else if (off < o2 + Languages.sizeOf(t2) && o2 < off + sz)
                    return (String*)0;
                }
            if (!have)
                {
                offs.add((Object*)Number.withI64(off));
                tys.add((Object*)one);
                }
            }
        // p: its phi, its step, the test, and the accesses.
        if (offs.count() == 0 || Languages.uses(lines, from, end, p) != accesses + 3)
            return (String*)0;
        // The struct, fields by offset, padding between.
        String* out = String.withCString("<{ ");
        Map* index = new Map();     // offset (as a string) -> field index
        i64 at2 = 0;
        u32 nf = 0;
        bool first = true;
        while (true)
            {
            i64 best = -1;
            u32 bk = 0;
            for (u32 k = 0; k < offs.count(); k = k + 1)
                {
                i64 o2 = ((Number*)offs.get(k)).asI64();
                if (o2 >= at2 && (best < 0 || o2 < best))
                    {
                    best = o2;
                    bk = k;
                    }
                }
            if (best < 0)
                break;
            if (best > at2)
                {
                out.appendFormat("%s[%ld x i8]", first ? "" : ", ", best - at2);
                first = false;
                nf = nf + 1;
                }
            out.appendFormat("%s%s", first ? "" : ", ", ((String*)tys.get(bk)).cString());
            first = false;
            index.set((Hashable*)String.withFormat("%ld", best), (Object*)Number.with(nf));
            nf = nf + 1;
            at2 = best + Languages.sizeOf((String*)tys.get(bk));
            }
        if (at2 < step)
            out.appendFormat(", [%ld x i8]", step - at2);
        out.appendCString(" }>");
        r._fieldLines = fLines;
        r._fieldIdx = new Array();
        for (u32 k = 0; k < fOffs.count(); k = k + 1)
            r._fieldIdx.add(index.get((Hashable*)String.withFormat("%ld", ((Number*)fOffs.get(k)).asI64())));
        Number* z = (Number*)index.get((Hashable*)String.withCString("0"));
        r._field0 = direct && z != (Number*)0 ? (i64)z.asU32() : -1;
        if (direct && z == (Number*)0)
            return (String*)0;
        return out;
        }

    // The one type every load and store through p has (`load T, ptr p`,
    // `store T v, ptr p`), with p used otherwise only by its step and the
    // test; or 0.
    static String* accessType(Array* lines, u32 from, u32 end, String* p)
        {
        String* ty = (String*)0;
        String* lk = String.withFormat(", ptr %s", p.cString());
        for (u32 i = from; i < end; i = i + 1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            u32 at = t.byteIndexOf(lk);
            if (at == String.notFound())
                continue;
            u32 e = at + lk.byteLength();
            if (e < t.byteLength() && LlvmName.isNameByte(t.byteAt(e)))
                continue;
            String* one = (String*)0;
            u32 ld = t.byteIndexOf(String.withCString(" = load "));
            if (ld != String.notFound() && ld < at)
                one = (String*)Languages.words(t.substringBytes(ld + 8, at - ld - 8).trimmed()).get(0);
            else if (t.hasPrefix(String.withCString("store ")))
                one = (String*)Languages.words(t.substringFromByte(6)).get(0);
            else
                continue;
            if (one == (String*)0 || (ty != (String*)0 && !ty.equals(one)))
                return (String*)0;
            ty = one;
            }
        return ty;
        }

    static i64 sizeOf(String* t)
        {
        if (t.equals(String.withCString("i8"))) return 1;
        if (t.equals(String.withCString("i16")) || t.equals(String.withCString("half")) || t.equals(String.withCString("bfloat"))) return 2;
        if (t.equals(String.withCString("i32")) || t.equals(String.withCString("float"))) return 4;
        if (t.equals(String.withCString("i64")) || t.equals(String.withCString("double")) || t.equals(String.withCString("ptr"))) return 8;
        return 0;
        }

    static i64 intOf(String* w)
        {
        i64 v = 0;
        if (w.byteLength() == 0)
            return 0;
        for (u32 i = 0; i < w.byteLength(); i = i + 1)
            {
            u8 c = w.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                return 0;
            v = v * 10 + (i64)(c - (u8)'0');
            }
        return v;
        }

    // How many times the value v appears in lines [from, end), as a whole name.
    static u32 uses(Array* lines, u32 from, u32 end, String* v)
        {
        u32 n = 0;
        for (u32 i = from; i < end; i = i + 1)
            {
            String* l = (String*)lines.get(i);
            for (u32 p = l.byteIndexOf(v); p != String.notFound(); p = l.byteIndexOf(v, p + 1))
                {
                u32 e = p + v.byteLength();
                if (e >= l.byteLength() || !LlvmName.isNameByte(l.byteAt(e)))
                    n = n + 1;
                }
            }
        return n;
        }

    // Whether a is `phi T [ s, %p ], [ %inc, %l ]` in the block's lines
    // [blockStart, upto), s a constant or a value not made in the block, with
    // `%inc = add ... T a, 1` in the function.
    static bool countsFromZero(Array* lines, u32 blockStart, u32 upto, u32 from, u32 end, String* a, String* ty)
        {
        String* head = String.withFormat("%s = phi %s ", a.cString(), ty.cString());
        for (u32 i = blockStart; i < upto; i = i + 1)
            {
            String* t = ((String*)lines.get(i)).trimmed();
            if (!t.hasPrefix(head))
                continue;
            Array* ins = t.substringFromByte(head.byteLength()).splitOnByte((u8)'[');
            String* inc = (String*)0;
            bool started = false;
            u32 n = 0;
            for (u32 k = 0; k < ins.count(); k = k + 1)
                {
                String* e = ((String*)ins.get(k)).trimmed();
                if (e.byteLength() == 0)
                    continue;
                n = n + 1;
                u32 comma = Languages.byteFrom(e, (u8)',', 0);
                if (comma == String.notFound())
                    return false;
                String* v = e.substringBytes(0, comma).trimmed();
                // The step's incoming is `add ... a, 1`; the other is the start.
                if (Languages.isIncOf(lines, from, end, v, a, ty))
                    inc = v;
                else if (!Languages.definedIn(lines, blockStart, upto, v))
                    started = true;
                }
            if (n != 2 || !started || inc == (String*)0)
                return false;
            String* addHead = String.withFormat("%s = add ", inc.cString());
            String* tail = String.withFormat(" %s %s, 1", ty.cString(), a.cString());
            for (u32 k = from; k < end; k = k + 1)
                {
                String* m = ((String*)lines.get(k)).trimmed();
                if (!m.hasPrefix(addHead))
                    continue;
                u32 p = m.byteIndexOf(tail);
                if (p == String.notFound())
                    return false;
                u32 e = p + tail.byteLength();
                return e == m.byteLength() || m.byteAt(e) == (u8)',';
                }
            return false;
            }
        return false;
        }

    // Whether v is `add ... T a, 1` in lines [from, end).
    static bool isIncOf(Array* lines, u32 from, u32 end, String* v, String* a, String* ty)
        {
        if (!v.hasPrefix(String.withCString("%")))
            return false;
        String* head = v.appending(String.withCString(" = add "));
        String* tail = String.withFormat(" %s %s, 1", ty.cString(), a.cString());
        for (u32 k = from; k < end; k = k + 1)
            {
            String* m = ((String*)lines.get(k)).trimmed();
            if (!m.hasPrefix(head))
                continue;
            u32 p = m.byteIndexOf(tail);
            if (p == String.notFound())
                return false;
            u32 e = p + tail.byteLength();
            return e == m.byteLength() || m.byteAt(e) == (u8)',';
            }
        return false;
        }

    // Whether v is made in lines [from, upto) (`v = ...`).
    static bool definedIn(Array* lines, u32 from, u32 upto, String* v)
        {
        if (!v.hasPrefix(String.withCString("%")))
            return false;
        String* head = String.withFormat("%s = ", v.cString());
        for (u32 i = from; i < upto; i = i + 1)
            if (((String*)lines.get(i)).trimmed().hasPrefix(head))
                return true;
        return false;
        }

    // `declare RET @name(PARAMS)` from a define line: the words up to the
    // parameter list's closing parenthesis, attributes after it dropped.
    static String* declarationOf(String* l)
        {
        u32 at = l.indexOfByte((u8)'@');
        if (at == String.notFound())
            return (String*)0;
        u32 p = at + 1;
        if (p < l.byteLength() && l.byteAt(p) == (u8)'"')
            {
            p = p + 1;
            while (p < l.byteLength() && l.byteAt(p) != (u8)'"')
                p = p + 1;
            }
        while (p < l.byteLength() && l.byteAt(p) != (u8)'(')
            p = p + 1;
        u32 depth = 0;
        u32 q = p;
        while (q < l.byteLength())
            {
            u8 c = l.byteAt(q);
            if (c == (u8)'(')
                depth = depth + 1;
            else if (c == (u8)')')
                {
                depth = depth - 1;
                if (depth == 0)
                    break;
                }
            q = q + 1;
            }
        if (q >= l.byteLength())
            return (String*)0;
        String* d = String.withCString("declare");
        d.append(l.substringBytes(6, q + 1 - 6));
        return d;
        }

    // The IR its compiler builds once xcc has taken its functions: an ODR
    // copy is kept (weak_odr, weak), since xcc's half may call one that the
    // compiler's half has inlined everywhere and would otherwise drop.
    static String* keepOdr(String* text)
        {
        String* r = text.replacing(String.withCString("\ndefine linkonce_odr "), String.withCString("\ndefine weak_odr "));
        return r.replacing(String.withCString("\ndefine linkonce "), String.withCString("\ndefine weak "));
        }
    }
