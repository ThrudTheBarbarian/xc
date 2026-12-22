// X86Link.xc — assemble x86-64 sources and link them, archives included.
// =================================================================
//
// The link that `xtldx86` performs and that the driver performs for
// `-A x86_64` are the same link, so it lives in ONE place. Duplicating it
// would guarantee the two drift, and a linker that behaves differently
// depending on which binary invoked it is the worst kind of difference to
// track down.
//
// Sources come in as ALREADY-SEPARATE strings, not concatenated: each one's
// local labels are namespaced before joining, because two clang-generated
// files both use `.LBB0_1` and without this every branch in the first would
// land in the second.
#import "Foundation.xc"
#import "Files.xc"
#import <X86Asm>
#import <SectionBytes>
#import <SortStable>
#import "X86AsmDefs.xc"
#import <Elf64>
#import "Elf64Defs.xc"
#import <ArResolve>
#import <ArArchive>
#import <ElfMerge>
#import <ElfObject>

class X86Link
    {
    bool _failed;
    String* _why;
    // -dynamic (glibc), set by linkGlibc: which library defines each import.
    bool _glibc;
    Map* _glibcMap; // symbol -> glibc library, from glibc-imports.map
    Map* _soDefs;   // symbol -> SONAME, from the .so inputs
    Map* _large;    // names of this unit's commons over 2 GB: defined, laid in the tail (#646)
    Array* _xtNeeds; // the runtime hand-offs (`__xt_…`) the .so inputs import
    bool _glibcShared; // a glibc LIBRARY: its __xt_ imports come from the program
    Map* _redirect;    // undefined name -> name, for the object files (setCAlloc)
    Map* _cExports;    // exported name -> the defined name it is (setCAlloc)

    void init(void)
        {
        _failed = false;
        _why = new String();
        _glibc = false;
        _glibcMap = new Map();
        _soDefs = new Map();
        _xtNeeds = (Array*)0;
        _glibcShared = false;
        _redirect = (Map*)0;
        _cExports = (Map*)0;
        }

    // A C or C++ program's heap (CAlloc.xc, in its objects): the object
    // files' undefined references named in `to` bind to the names it maps
    // them to, and the executable also exports each name of `exports` as the
    // function it maps to (glibc's free, realloc and malloc_usable_size as
    // the heap's), so its libraries' calls reach them.
    void setCAlloc(Map* to, Map* exports)
        {
        _redirect = to;
        _cExports = exports;
        }
    bool failed(void)
        {
        return _failed;
        }
    String* why(void)
        {
        return _why;
        }
    void fail(String* w)
        {
        if (!_failed)
            {
            _failed = true;
            _why = w;
            }
        }

    // `.L<rest>` becomes `.L<index>Z<rest>` — what the reference linker does,
    // and what lets two separately compiled files be joined at all. Labels
    // only (#290); the one implementation is AsmText's.
    static String* namespaceLocals(String* s, u32 idx)
        {
        return AsmText.namespaceLocals(s, idx);
        }

    // srcs: assembly texts, in order. objs/ars: paths.
    // A SHARED OBJECT rather than an executable: the same assembly, laid out
    // as ET_DYN with a soname, an export list and the module interface. Kept
    // beside link() rather than folded into it because the two disagree about
    // almost everything after the assembler — segment layout, symbol tables,
    // relocation kinds — and a flag threaded through all of that is how one of
    // them ends up quietly emitting the other's shape.
    // `exports` may be null, in which case the library publishes what the
    // ASSEMBLER saw declared `.globl` — which is what the reference does, and
    // what makes "public" a property of the code rather than of the caller.
    Data* linkShared(Array* srcs, Array* objs, Array* ars, String* soname,
                     Array* exports, Array* needed, String* runpath, Array* iface)
        {
        String* src = new String();
        for (u32 k = (u32)0; k < srcs.count(); k = k + (u32)1)
            {
            String* one = (String*)srcs.get(k);
            if (srcs.count() > (u32)1)
                one = X86Link.namespaceLocals(one, k);
            src.append(one);
            src.appendCString("\n");
            }
        X86Asm* a = new X86Asm();
        a.assemble(src);
        if (a.failed())
            {
            fail(String.withCString("assembly failed: ").appending(a.why()));
            return (Data*)0;
            }
        // This unit's own COMMON tentative globals get real storage — an image
        // has no separate stage to allocate them (bug 36 cross-object). Foreign
        // `.o` commons are resolved by the merge below.
        a.demoteCommonsToLocalData();
        // This unit's commons over 2 GB: defined, laid in the writer's tail,
        // as in an executable (#646). A library left them out and refused
        // them as undefined (#1739).
        _large = new Map();
        for (u32 k = (u32)0; k < a.largeCommons().count(); k = k + (u32)1)
            _large.set((Hashable*)((Array*)a.largeCommons().get(k)).get((u32)0), (Object*)Number.withU32((u32)1));
        Array* pub = exports != (Array*)0 ? exports : a.globalSyms();
        // A glibc library exports only the listed names it declares global
        // (the reference's -exports): never the runtime.
        if (_glibc && exports != (Array*)0)
            {
            pub = new Array();
            // The globals as a set, once, not a scan per export (#335).
            Map* globals = new Map();
            Array* gs = a.globalSyms();
            for (u32 k = (u32)0; k < gs.count(); k = k + (u32)1)
                globals.set((Hashable*)gs.get(k), gs.get(k));
            for (u32 k = (u32)0; k < exports.count(); k = k + (u32)1)
                if (globals.get((Hashable*)exports.get(k)) != (Object*)0)
                    pub.add(exports.get(k));
            }
        Elf64* e = new Elf64();
        e.setLargeTail(a.largeCommons());
        // The definitions every image carrying them shares (#1696).
        e.setInterposed(a.weakDefs());
        if (objs.count() == (u32)0 && ars.count() == (u32)0)
            {
            if (_glibc)
                {
                needed = glibcNeeded(a.symbols(), a.fixups(), needed);
                if (needed == (Array*)0)
                    return (Data*)0;
                }
            e.sharedObject(a.text().toData(), a.data(),
                           a.symbols(), a.dataSyms(),
                           pub, a.fixups(), soname, needed,
                           (String*)0, runpath, iface, new Array(),
                           new SectionBytes(), new Array(), (u32)1);
            }
        else
            {
            MergedImage* im = seedFrom(a);
            for (u32 k = (u32)0; k < objs.count(); k = k + (u32)1)
                {
                String* op = (String*)objs.get(k);
                Data* od = Files.readData(op);
                if (od == (Data*)0)
                    {
                    fail(String.withCString("cannot read ").appending(op));
                    return (Data*)0;
                    }
                ElfObject* oo = ElfObject.parse(od);
                if (!oo.ok())
                    {
                    fail(op.appending(String.withCString(" is not a readable x86-64 object")));
                    return (Data*)0;
                    }
                ElfMerge.merge(im, oo, op, k);
                if (im.failed())
                    {
                    fail(im.why());
                    return (Data*)0;
                    }
                }
            if (ars.count() > (u32)0)
                {
                pullFromArchives(im, ars, (Array*)0);
                if (im.failed())
                    {
                    fail(im.why());
                    return (Data*)0;
                    }
                }
            if (!applyStaticTls(im))
                return (Data*)0;
            if (_glibc)
                {
                needed = glibcNeeded(im.syms(), im.fixups(), needed);
                if (needed == (Array*)0)
                    return (Data*)0;
                }
            e.setLargeTail(X86Link.largeTailFor(a, im));
            e.sharedObject(im.text(),
                           im.data(),
                           im.syms(), im.dataSyms(), pub, im.fixups(),
                           soname, needed, (String*)0, runpath, iface, new Array(),
                           im.bss(), im.bssSyms(), im.bssAlign());
            }
        if (e.failed())
            {
            fail(e.why());
            return (Data*)0;
            }
        return e.bytes();
        }

    // A DYNAMICALLY-LINKED executable: the same ET_DYN image as a shared object
    // plus PT_PHDR, PT_INTERP and an entry point, with a DT_NEEDED per library.
    // ld.so processes the same PT_DYNAMIC either way, which is why one writer
    // covers both.
    //
    // This is what lets `#import <Lib>` reach a `.so` at run time: a STATIC
    // executable has no interpreter and no DT_NEEDED, so the library it named
    // is simply not there when it runs.
    // `alsoExport` are names the LIBRARIES need from us. A `.so` this program
    // loads imports its libc from the program — one libc in the image, and the
    // executable is the provider — so anything it left undefined that we
    // define has to appear in OUR dynamic symbol table or ld.so cannot bind
    // it. Without this the library loaded and died on `undefined symbol:
    // calloc`, which the app had all along, privately.
    Data* linkDynamic(Array* srcs, Array* objs, Array* ars, String* entry,
                      Array* needed, String* runpath, Array* alsoExport)
        {
        String* src = new String();
        for (u32 k = (u32)0; k < srcs.count(); k = k + (u32)1)
            {
            String* one = (String*)srcs.get(k);
            if (srcs.count() > (u32)1)
                one = X86Link.namespaceLocals(one, k);
            src.append(one);
            src.appendCString("\n");
            }
        X86Asm* a = new X86Asm();
        a.assemble(src);
        if (a.failed())
            {
            fail(String.withCString("assembly failed: ").appending(a.why()));
            return (Data*)0;
            }
        // This unit's own COMMON tentative globals get real storage — an image
        // has no separate stage to allocate them (bug 36 cross-object). Foreign
        // `.o` commons are resolved by the merge below.
        a.demoteCommonsToLocalData();
        // This unit's commons over 2 GB: defined, laid in the writer's tail (#646).
        _large = new Map();
        for (u32 k = (u32)0; k < a.largeCommons().count(); k = k + (u32)1)
            _large.set((Hashable*)((Array*)a.largeCommons().get(k)).get((u32)0), (Object*)Number.withU32((u32)1));
        Array* pub = new Array();
        // Under -dynamic nothing is exported: the runtime's own memset/random/
        // sqrt must not interpose on a C library's calls.
        for (u32 k = (u32)0; !_glibc && k < a.globalSyms().count(); k = k + (u32)1)
            pub.add(a.globalSyms().get(k));
        for (u32 k = (u32)0; alsoExport != (Array*)0 && k < alsoExport.count();
             k = k + (u32)1)
            if (!_glibc || a.symbols().get((Hashable*)alsoExport.get(k)) != (Object*)0)
                pub.add(alsoExport.get(k));
        Elf64* e = new Elf64();
        e.setLargeTail(a.largeCommons());
        if (objs.count() == (u32)0 && ars.count() == (u32)0)
            {
            if (_glibc)
                {
                needed = glibcNeeded(a.symbols(), a.fixups(), needed);
                if (needed == (Array*)0)
                    return (Data*)0;
                }
            e.sharedObject(a.text().toData(), a.data(),
                           a.symbols(), a.dataSyms(),
                           pub, a.fixups(), (String*)0, needed,
                           entry, runpath, new Array(), new Array(),
                           new SectionBytes(), new Array(), (u32)1);
            }
        else
            {
            MergedImage* im = seedFrom(a);
            for (u32 k = (u32)0; k < objs.count(); k = k + (u32)1)
                {
                String* op = (String*)objs.get(k);
                Data* od = Files.readData(op);
                if (od == (Data*)0)
                    {
                    fail(String.withCString("cannot read ").appending(op));
                    return (Data*)0;
                    }
                ElfObject* oo = ElfObject.parse(od);
                if (!oo.ok())
                    {
                    fail(op.appending(String.withCString(" is not a readable x86-64 object")));
                    return (Data*)0;
                    }
                if (_redirect != (Map*)0)
                    oo.redirectUndefined(_redirect);
                ElfMerge.merge(im, oo, op, k);
                if (im.failed())
                    {
                    fail(im.why());
                    return (Data*)0;
                    }
                }
            if (ars.count() > (u32)0)
                {
                // (the pull itself is shared with the static path: pullFromArchives)
                pullFromArchives(im, ars, alsoExport);
                if (im.failed())
                    {
                    fail(im.why());
                    return (Data*)0;
                    }
                }
            if (_glibc ? !applyDynamicTls(im, e) : !applyStaticTls(im))
                return (Data*)0;
            // The heap's exports (setCAlloc): each a second name for its
            // function, in the dynamic symbol table.
            if (_cExports != (Map*)0)
                {
                Array* ks = _cExports.allKeys();
                Elf64.sortStrings(ks);
                for (u32 k = (u32)0; k < ks.count(); k = k + (u32)1)
                    {
                    String* as = (String*)ks.get(k);
                    Object* at = im.syms().get(_cExports.get((Hashable*)as));
                    if (at == (Object*)0)
                        continue;
                    im.syms().set((Hashable*)as, at);
                    pub.add((Object*)as);
                    }
                }
            // The init/fini array bounds and the weak-undef zeroes, exactly as
            // the static path synthesises them: musl's start/exit code walks
            // those arrays, and a dynamic image needs them just as much.
            Array* absSyms = synthesizeLinkerSymbols(im);
            if (_glibc)
                {
                needed = glibcNeeded(im.syms(), im.fixups(), needed);
                if (needed == (Array*)0)
                    return (Data*)0;
                }
            e.setLargeTail(X86Link.largeTailFor(a, im));
            e.sharedObject(im.text(),
                           im.data(),
                           im.syms(), im.dataSyms(), pub, im.fixups(),
                           (String*)0, needed, entry, runpath, new Array(), absSyms,
                           im.bss(), im.bssSyms(), im.bssAlign());
            }
        if (e.failed())
            {
            fail(e.why());
            return (Data*)0;
            }
        return e.bytes();
        }

    // `xcc -dynamic`: an executable linked dynamically against glibc and the
    // .so libraries in `sos`. The import map (glibc-imports.map's text) says
    // which glibc library defines each name; each .so answers for itself. An
    // import nothing defines fails the link here, not in ld.so at load.
    // The commons over 2 GB for the writer's tail: this unit's and the
    // merged objects', with the placeholders the merge kept the objects'
    // names defined by dropped, so they are not written at a false address
    // (#646).
    static Array* largeTailFor(X86Asm* a, MergedImage* im)
        {
        Array* all = new Array();
        for (u32 i = (u32)0; i < a.largeCommons().count(); i = i + (u32)1)
            all.add(a.largeCommons().get(i));
        for (u32 i = (u32)0; i < im.largeTail().count(); i = i + (u32)1)
            {
            Array* e = (Array*)im.largeTail().get(i);
            im.syms().remove((Hashable*)e.get((u32)0));
            all.add((Object*)e);
            }
        return all;
        }

    Data* linkGlibc(Array* srcs, Array* objs, Array* ars, String* entry,
                    Array* sos, String* mapText, String* runpath)
        {
        Array* needed = glibcSetup(sos, mapText);
        if (needed == (Array*)0)
            return (Data*)0;
        return linkDynamic(srcs, objs, ars, entry, needed, runpath, _xtNeeds);
        }

    // `xcc --emit-lib` on Linux (from 0.73): a SHARED library linked against
    // glibc and the .so libraries in `sos`, exporting only `exports`.
    Data* linkGlibcShared(Array* srcs, Array* objs, Array* ars, Array* sos, String* mapText,
                          String* soname, Array* exports, String* runpath, Array* iface)
        {
        Array* needed = glibcSetup(sos, mapText);
        if (needed == (Array*)0)
            return (Data*)0;
        _glibcShared = true;
        return linkShared(srcs, objs, ars, soname, exports, needed, runpath, iface);
        }

    // The import map and the .so inputs of a glibc link: which library defines
    // each name, and the libraries' sonames in order (0 after failing). The
    // xc runtime's own hand-offs a library imports (`__xt_lib_ctors`) go in
    // _xtNeeds: only the executable can provide them.
    Array* glibcSetup(Array* sos, String* mapText)
        {
        _glibc = true;
        _xtNeeds = new Array();
        Array* lines = mapText.splitOnByte((u8)'\n');
        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* line = (String*)lines.get(i);
            if (line.byteLength() == (u32)0 || line.byteAt((u32)0) == (u8)'#')
                continue;
            Array* kv = line.splitOnByte((u8)'\t');
            if (kv.count() == (u32)2 && _glibcMap.get((Hashable*)kv.get((u32)0)) == (Object*)0)
                _glibcMap.set((Hashable*)kv.get((u32)0), kv.get((u32)1));
            }
        Array* needed = new Array();
        for (u32 i = (u32)0; i < sos.count(); i = i + (u32)1)
            {
            String* path = (String*)sos.get(i);
            ElfSharedInfo* info = Elf64.sharedInfo(path);
            if (info == (ElfSharedInfo*)0)
                {
                fail(String.withCString("error: '").appending(path)
                         .appending(String.withCString("' is not a readable x86-64 shared object")));
                return (Array*)0;
                }
            for (u32 k = (u32)0; k < info.undefined().count(); k = k + (u32)1)
                {
                String* u = (String*)info.undefined().get(k);
                if (u.hasPrefix(String.withCString("__xt_")) && !Elf64.hasName(_xtNeeds, u))
                    _xtNeeds.add((Object*)u);
                }
            if (info.soname().byteLength() > (u32)0 && !Elf64.hasName(needed, info.soname()))
                needed.add((Object*)info.soname());
            for (u32 k = (u32)0; k < info.exported().count(); k = k + (u32)1)
                {
                Hashable* n = (Hashable*)info.exported().get(k);
                if (_soDefs.get(n) == (Object*)0)
                    _soDefs.set(n, (Object*)info.soname());
                }
            }
        return needed;
        }

    // The DT_NEEDED list for a -dynamic image, or 0 after failing: the glibc
    // libraries the program actually uses (sorted), then the .so libraries in
    // the order they were given. Exactly the reference linker's --glibc order.
    Array* glibcNeeded(Map* syms, Array* fixups, Array* sos)
        {
        Array* mapLibs = new Array();
        Array* missing = new Array();
        for (u32 i = (u32)0; i < fixups.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fixups.get(i);
            if (f.symbol() == (String*)0 || f.symbol().byteLength() == (u32)0)
                continue;
            if (syms.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            if (_large != (Map*)0 && _large.get((Hashable*)f.symbol()) != (Object*)0)
                continue;   // a common over 2 GB, laid in the tail (#646)
            if (_soDefs.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            Object* lib = _glibcMap.get((Hashable*)f.symbol());
            if (lib != (Object*)0)
                {
                if (!Elf64.hasName(mapLibs, (String*)lib))
                    mapLibs.add(lib);
                }
            // A library's xc runtime hand-offs are the program's (the reference explains).
            else if (_glibcShared && f.symbol().hasPrefix(String.withCString("__xt_")))
                continue;
            else if (!Elf64.hasName(missing, f.symbol()))
                missing.add((Object*)f.symbol());
            }
        if (missing.count() > (u32)0)
            {
            Elf64.sortStrings(missing);
            String* w = String.withCString(missing.count() == (u32)1 ? "error: undefined symbol: "
                                                                      : "error: undefined symbols: ");
            for (u32 i = (u32)0; i < missing.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    w.appendCString(", ");
                w.append((String*)missing.get(i));
                }
            w.appendCString(missing.count() == (u32)1
                                ? " — no library on the link defines it (glibc, or a -l library)"
                                : " — no library on the link defines them (glibc, or a -l library)");
            fail(w);
            return (Array*)0;
            }
        Elf64.sortStrings(mapLibs);
        for (u32 i = (u32)0; i < sos.count(); i = i + (u32)1)
            if (!Elf64.hasName(mapLibs, (String*)sos.get(i)))
                mapLibs.add(sos.get(i));
        return mapLibs;
        }

    Data* link(Array* srcs, Array* objs, Array* ars, String* entry)
        {
        String* src = new String();
        for (u32 k = (u32)0; k < srcs.count(); k = k + (u32)1)
            {
            String* one = (String*)srcs.get(k);
            if (srcs.count() > (u32)1)
                one = X86Link.namespaceLocals(one, k);
            src.append(one);
            src.appendCString("\n");
            }
        X86Asm* a = new X86Asm();
        a.assemble(src);
        if (a.failed())
            {
            fail(String.withCString("assembly failed: ").appending(a.why()));
            return (Data*)0;
            }
        // This unit's own COMMON tentative globals get real storage — an image
        // has no separate stage to allocate them (bug 36 cross-object). Foreign
        // `.o` commons are resolved by the merge below.
        a.demoteCommonsToLocalData();

        Elf64* e = new Elf64();
        // This unit's commons over 2 GB: laid after everything, in memory only (#646).
        e.setLargeTail(a.largeCommons());
        if (objs.count() == (u32)0 && ars.count() == (u32)0)
            {
            // No foreign input: the original path, byte for byte.
            e.staticExecutable(a.text(), a.data(), a.symbols(), a.dataSyms(),
                               a.fixups(), entry);
            }
        else
            {
            MergedImage* im = seedFrom(a);
            moveSeedZeros(im, a.zeroStart(), a.zeroSyms());
            u32 seedTextEnd = im.text().length(); // seed/runtime kept wholesale by the GC
            u32 seedDataEnd = im.data().length();
            for (u32 k = (u32)0; k < objs.count(); k = k + (u32)1)
                {
                String* op = (String*)objs.get(k);
                Data* od = Files.readData(op);
                if (od == (Data*)0)
                    {
                    fail(String.withCString("cannot read ").appending(op));
                    return (Data*)0;
                    }
                ElfObject* oo = ElfObject.parse(od);
                if (!oo.ok())
                    {
                    fail(op.appending(String.withCString(" is not a readable x86-64 object")));
                    return (Data*)0;
                    }
                ElfMerge.merge(im, oo, op, k);
                if (im.failed())
                    {
                    fail(im.why());
                    return (Data*)0;
                    }
                }
            if (ars.count() > (u32)0)
                {
                pullFromArchives(im, ars, (Array*)0);
                if (im.failed())
                    {
                    fail(im.why());
                    return (Data*)0;
                    }
                }
            if (!applyStaticTls(im))
                return (Data*)0;
            Array* absSyms = synthesizeLinkerSymbols(im);
            im.gcDead(seedTextEnd, seedDataEnd, entry); // bug 196: drop dead code and data
            e.setLargeTail(X86Link.largeTailFor(a, im));
            e.staticExecutableAbs(im.text(),
                                  im.data(),
                                  im.syms(), im.dataSyms(), absSyms,
                                  im.fixups(), entry,
                                  im.bss(), im.bssSyms(), im.bssAlign());
            }
        if (e.failed())
            {
            fail(e.why());
            return (Data*)0;
            }

        return e.bytes();
        }

    // The archive fixpoint, EXACTLY as xtcln-x86_64 runs it (bug 133): each
    // round recomputes what the IMAGE still lacks — every fixup naming a
    // symbol nothing merged so far defines, weak or not, plus what the shared
    // deps import — and then walks the whole pool in archive order, taking
    // every untaken member that defines one of them. A member's own
    // undefineds are not chased by themselves: they are simply undefined in
    // the image next round, which is where the crt's `__environ` and `__libc`
    // already answer them. The first port chased them in a private want-list
    // that never saw the image, so musl's __environ.lo and libc.lo were
    // pulled to define what crt-linux.s had defined all along — 256 bytes of
    // duplicate data the reference never linked. Members are namespaced by
    // their POOL index (1000 + mi), as the reference does, not by pick order.
    static String* lastComponent(String* path)
        {
        u32 cut = (u32)0;
        for (u32 i = (u32)0; i < path.byteLength(); i = i + (u32)1)
            if (path.byteAt(i) == (u8)'/')
                cut = i + (u32)1;
        if (cut == (u32)0)
            return path;
        return path.substringBytes(cut, path.byteLength() - cut);
        }

    void pullFromArchives(MergedImage* im, Array* ars, Array* alsoWant)
        {
        ArResolve* r = new ArResolve();
        for (u32 k = (u32)0; k < ars.count(); k = k + (u32)1)
            r.addArchive((String*)ars.get(k));
        Array* pool = r.members();
        Map* taken = new Map();
        bool progress = true;
        while (progress)
            {
            progress = false;
            Map* needed = new Map();
            Array* want = stillUndefined(im);
            for (u32 q = (u32)0; q < want.count(); q = q + (u32)1)
                needed.set((Hashable*)want.get(q), (Object*)Number.withU32((u32)1));
            for (u32 q = (u32)0; alsoWant != (Array*)0 && q < alsoWant.count(); q = q + (u32)1)
                {
                String* u = (String*)alsoWant.get(q);
                if (im.syms().get((Hashable*)u) != (Object*)0)
                    continue;
                needed.set((Hashable*)u, (Object*)Number.withU32((u32)1));
                }
            if (needed.count() == (u32)0)
                break;
            for (u32 mi = (u32)0; mi < pool.count(); mi = mi + (u32)1)
                {
                Number* key = Number.withU32(mi);
                if (taken.get((Hashable*)key) != (Object*)0)
                    continue;
                ArPick* pk = (ArPick*)pool.get(mi);
                Array* def = pk.object().definedNames();
                bool defines = false;
                for (u32 k = (u32)0; k < def.count() && !defines; k = k + (u32)1)
                    if (needed.get((Hashable*)def.get(k)) != (Object*)0)
                        defines = true;
                if (!defines)
                    continue;
                taken.set((Hashable*)key, (Object*)Number.withU32((u32)1));
                progress = true;
                String* label = String.withString(X86Link.lastComponent(pk.archive()));
                label.appendCString("(");
                label.append(pk.member().name());
                label.appendCString(")");
                ElfMerge.merge(im, pk.object(), label, (u32)1000 + mi);
                if (im.failed())
                    return;
                }
            }
        }

    // ── static local-exec TLS (bug 139: the port had none) ───────────────
    // The per-thread block sits at [%fs - R, %fs): variant II, R = the TLS
    // image size rounded to 16. The image itself is stored in the crt's
    // __xt_tls_hdr data area ([0]=R, [8..8+R) = bytes) — the startup and
    // _xt_tcb_alloc copy it below every tcb, whose 248 reserved bytes cap R
    // at 240 (a hard error, not a silent overrun). Each TPOFF32 becomes the
    // CONSTANT tlsOff - R carried in the fixup's addend; the writer stores it
    // with no symbol lookup. Exactly xtcln-x86_64's rule — a foreign
    // `__thread` object linked and RAN WRONG (fs:[0]) before this existed.
    bool applyStaticTls(MergedImage* im)
        {
        Array* fix = im.fixups();
        if (im.tls().length() == (u32)0)
            {
            for (u32 i = (u32)0; i < fix.count(); i = i + (u32)1)
                {
                X86Fixup* f = (X86Fixup*)fix.get(i);
                if (f.kind() == (u32)X86FIX_TPOFF32)
                    {
                    fail(String.withCString("TPOFF32 for '").appending(f.symbol()).appending(String.withCString("' with no TLS sections in the link")));
                    return false;
                    }
                }
            return true;
            }
        u32 R = (im.tls().length() + (u32)15) & ~(u32)15;
        if (R > (u32)240)
            {
            fail(String.withCString("static TLS needs more than the 240 bytes the runtime reserves below each thread block"));
            return false;
            }
        String* hn = String.withCString("__xt_tls_hdr");
        Object* hdr = im.syms().get((Hashable*)hn);
        bool inData = false;
        for (u32 i = (u32)0; i < im.dataSyms().count(); i = i + (u32)1)
            if (((String*)im.dataSyms().get(i)).equals(hn))
                inData = true;
        if (hdr == (Object*)0 || !inData)
            {
            fail(String.withCString("TLS inputs need the crt's __xt_tls_hdr (is the runtime missing?)"));
            return false;
            }
        u32 ho = ((Number*)hdr).asU32();
        if (ho + (u32)8 + (u32)240 > im.data().length())
            {
            fail(String.withCString("__xt_tls_hdr area truncated"));
            return false;
            }
        // R as a little-endian u64: the low four bytes carry it (a u32 shift
        // by 32 is not a zero — it wraps — so the high half is written as 0).
        for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
            im.data().setByteAt(ho + i, i < (u32)4 ? (u8)((R >> (i * (u32)8)) & (u32)$FF) : (u8)0);
        for (u32 i = (u32)0; i < im.tls().length(); i = i + (u32)1)
            im.data().setByteAt(ho + (u32)8 + i, im.tls().byteAt(i));
        for (u32 i = (u32)0; i < fix.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fix.get(i);
            if (f.kind() != (u32)X86FIX_TPOFF32)
                continue;
            Object* lo = im.tlsSyms().get((Hashable*)f.symbol());
            if (lo == (Object*)0)
                {
                fail(String.withCString("undefined TLS symbol '").appending(f.symbol()).appending(String.withCString("'")));
                return false;
                }
            i32 a = (i32)((Number*)lo).asU32() - (i32)R + f.addend();
            fix.set(i, (Object*)X86Fixup.make(f.offset(), (u32)X86FIX_TPOFF32, String.withCString(""), a));
            }
        for (u32 i = (u32)0; i < im.tlsAbs().count(); i = i + (u32)1)
            {
            TlsAbsReloc* r = (TlsAbsReloc*)im.tlsAbs().get(i);
            fix.add((Object*)X86Fixup.make(ho + (u32)8 + r.off(), (u32)X86FIX_ABS64, r.sym(), (i32)r.addend()));
            }
        return true;
        }

    // ── a glibc executable's TLS ────────────────────────────────────────
    // The template goes at the end of the data, on its alignment, with a
    // PT_TLS that tells ld.so to give every thread a copy: for the
    // executable that block sits at [%fs - R, %fs), R = the template's size
    // rounded up to its alignment (variant II, as for the static runtime,
    // with no size cap). Each TPOFF32 becomes the constant tlsOff - R;
    // a pointer inside the template is an ABS64 in the data like any other
    // (ld.so relocates the template before it copies it).
    bool applyDynamicTls(MergedImage* im, Elf64* e)
        {
        Array* fix = im.fixups();
        u32 n = im.tls().length();
        if (n == (u32)0)
            return applyStaticTls(im); // nothing to place; its checks still hold
        u32 al = im.tlsAlignMax() < (u32)16 ? (u32)16 : im.tlsAlignMax();
        SectionBytes* d = im.data();
        while ((d.length() & (al - (u32)1)) != (u32)0)
            d.appendByte((u8)0);
        u32 t0 = d.length();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            d.appendByte(im.tls().byteAt(i));
        u32 R = (n + al - (u32)1) & ~(al - (u32)1);
        for (u32 i = (u32)0; i < fix.count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)fix.get(i);
            if (f.kind() != (u32)X86FIX_TPOFF32)
                continue;
            Object* lo = im.tlsSyms().get((Hashable*)f.symbol());
            if (lo == (Object*)0)
                {
                fail(String.withCString("undefined TLS symbol '").appending(f.symbol()).appending(String.withCString("'")));
                return false;
                }
            i32 a = (i32)((Number*)lo).asU32() - (i32)R + f.addend();
            fix.set(i, (Object*)X86Fixup.make(f.offset(), (u32)X86FIX_TPOFF32, String.withCString(""), a));
            }
        for (u32 i = (u32)0; i < im.tlsAbs().count(); i = i + (u32)1)
            {
            TlsAbsReloc* r = (TlsAbsReloc*)im.tlsAbs().get(i);
            fix.add((Object*)X86Fixup.make(t0 + r.off(), (u32)X86FIX_ABS64, r.sym(), (i32)r.addend()));
            }
        e.setTls(t0, n, al);
        return true;
        }

    // The image starts as what WE assembled; foreign objects merge on top, so
    // their offsets are relative to the end of ours.
    MergedImage* seedFrom(X86Asm* a)
        {
        MergedImage* im = new MergedImage();
        im.text().append(a.text().toData());
        im.data().append(a.data());
        Array* keys = a.symbols().allKeys();
        for (u32 i = (u32)0; i < keys.count(); i = i + (u32)1)
            {
            String* k = (String*)keys.get(i);
            im.syms().set((Hashable*)k, a.symbols().get((Hashable*)k));
            }
        for (u32 i = (u32)0; i < a.dataSyms().count(); i = i + (u32)1)
            im.dataSyms().add(a.dataSyms().get(i));
        for (u32 i = (u32)0; i < a.fixups().count(); i = i + (u32)1)
            im.fixups().add(a.fixups().get(i));
        return im;
        }

    // The program's zero-filled storage, its .bss and its commons, is the
    // tail of its data. The objects' and the C library's data merged after it
    // would make those zeros file bytes (a 40 MB global, a 40 MB file), so the
    // tail moves into the image's zero-fill region first (#782). Each offset
    // keeps its residue modulo 64 KB (the region is led by as many zero
    // bytes and aligned on 64 KB), so every alignment inside it holds. Left
    // where it is if any byte of it is not zero or any data fixup lands in
    // it. As the reference.
    void moveSeedZeros(MergedImage* im, u32 zs, NameSet* zeroSyms)
        {
        SectionBytes* d = im.data();
        u32 end = d.length();
        if (zs >= end)
            return;
        for (u32 i = zs; i < end; i = i + (u32)1)
            if (d.byteAt(i) != (u8)0)
                return;
        for (u32 i = (u32)0; i < im.fixups().count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)im.fixups().get(i);
            if ((f.kind() == (u32)X86FIX_ABS64 || f.kind() == (u32)X86FIX_PC32DATA || f.kind() == (u32)X86FIX_RVA32)
                && f.offset() >= zs)
                return;
            }
        // Only the tail's own names move (the .bss labels and the commons). A
        // label of the data before it may sit at its first byte, as the end of
        // a table does (__xt_ctors_end), and stays the end of the data; any
        // other name inside the tail leaves it where it is.
        for (u32 i = (u32)0; i < im.dataSyms().count(); i = i + (u32)1)
            {
            String* nm = (String*)im.dataSyms().get(i);
            if (!zeroSyms.has(nm) && ((Number*)im.syms().get((Hashable*)nm)).asU32() > zs)
                return;
            }
        u32 lead = zs & (u32)$FFFF;
        im.bss().appendZeros(lead + (end - zs));
        // A zero-fill name stays a data name too: the writer resolves it as a
        // data address, rebased onto the region (as the merge does).
        Array* moved = new Array();
        for (u32 i = (u32)0; i < im.dataSyms().count(); i = i + (u32)1)
            {
            String* nm = (String*)im.dataSyms().get(i);
            u32 off = ((Number*)im.syms().get((Hashable*)nm)).asU32();
            if (off >= zs && zeroSyms.has(nm))
                {
                im.syms().set((Hashable*)nm, (Object*)Number.withU32(lead + off - zs));
                moved.add((Object*)nm);
                }
            }
        // In name order, as the reference walks its set.
        SortStable.byString(moved);
        for (u32 i = (u32)0; i < moved.count(); i = i + (u32)1)
            im.bssSyms().add(moved.get(i));
        d.setContents(d.subrange((u32)0, zs));
        if (im.bssAlign() < (u32)65536)
            im.setBssAlign((u32)65536);
        }

    // Everything the image still refers to and does not define.
    Array* stillUndefined(MergedImage* im)
        {
        Array* out = new Array();
        Map* seen = new Map();
        for (u32 i = (u32)0; i < im.fixups().count(); i = i + (u32)1)
            {
            X86Fixup* f = (X86Fixup*)im.fixups().get(i);
            if (f.symbol() == 0 || f.symbol().byteLength() == (u32)0)
                continue;
            if (im.syms().get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            if (seen.get((Hashable*)f.symbol()) != (Object*)0)
                continue;
            seen.set((Hashable*)f.symbol(), (Object*)Number.withU32((u32)1));
            out.add((Object*)f.symbol());
            }
        return out;
        }

    // The symbols a LINKER provides rather than any object. Called AFTER the
    // archive fixpoint and not before: "nothing defines it" only becomes a
    // fact once the pull has finished.
    Array* synthesizeLinkerSymbols(MergedImage* im)
        {
        // The objects' constructors join the program's table first.
        ElfMerge.placeCtors(im);
        // …and their frame tables (gathered), one table for __register_frame.
        ElfMerge.placeEh(im);
        Array* abs = new Array();
        // The init/fini array bounds, all equal — so musl's start/exit code
        // walks an EMPTY array. No member of any archive we link carries an
        // .init_array/.fini_array section, so equal bounds is the truthful
        // answer and not a stub standing in for one.
        Array* bounds = new Array();
        bounds.add((Object*)String.withCString("__preinit_array_start"));
        bounds.add((Object*)String.withCString("__preinit_array_end"));
        bounds.add((Object*)String.withCString("__init_array_start"));
        bounds.add((Object*)String.withCString("__init_array_end"));
        bounds.add((Object*)String.withCString("__fini_array_start"));
        bounds.add((Object*)String.withCString("__fini_array_end"));
        // ALL six appear once ANY is wanted — the reference's rule, and the
        // one that makes the two linkers' symbol tables agree (133).
        Array* want = stillUndefined(im);
        bool asked = false;
        for (u32 i = (u32)0; i < bounds.count() && !asked; i = i + (u32)1)
            for (u32 k = (u32)0; k < want.count() && !asked; k = k + (u32)1)
                if (((String*)want.get(k)).equals((String*)bounds.get(i)))
                    asked = true;
        // Text offset 0 — an ADDRESS (the image's text base), not an absolute
        // zero: the reference resolves a fixup naming a bound to 0x4000f0, and
        // treating them as abs here left a data word 0 where it stores that
        // address (the last 8 bytes of 133). Only the weak-undefs are abs.
        for (u32 i = (u32)0; asked && i < bounds.count(); i = i + (u32)1)
            {
            String* b = (String*)bounds.get(i);
            if (im.syms().get((Hashable*)b) != (Object*)0)
                continue;
            im.syms().set((Hashable*)b, (Object*)Number.withU32((u32)0));
            }
        // A WEAK undefined that survived the fixpoint resolves to ABSOLUTE
        // zero — what `if (&_DYNAMIC)`-style probes are written against.
        for (u32 i = (u32)0; i < im.weakUndef().count(); i = i + (u32)1)
            {
            String* w = (String*)im.weakUndef().get(i);
            if (im.syms().get((Hashable*)w) != (Object*)0)
                continue;
            im.syms().set((Hashable*)w, (Object*)Number.withU32((u32)0));
            abs.add((Object*)w);
            }
        return abs;
        }
    }
