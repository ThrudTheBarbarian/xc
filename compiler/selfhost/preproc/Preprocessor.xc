// Preprocessor.xc — the xtc preprocessor, written in xtc.
// =================================================================
//
// self-hosting M5, the second module ported (after the lexer, M4). A faithful
// port of src/xtc/preprocessor/XTPreprocessor.m: comment stripping, line
// continuation, #import / #include with the quote-vs-angle search order,
// #define / #undef with parameters, varargs, `#` stringize and `##` paste,
// #if / #ifdef / #ifndef / #elif / #else / #endif with a full integer
// expression evaluator, #warning / #error, and the `#line N "file"` stream that
// keeps the lexer's positions pointing at the original source.
//
// The output is compared BYTE FOR BYTE against the Objective-C original
// (selfhost/tools/pp-diff.sh), so behaviour is copied rather than improved,
// including the parts that look odd:
//
//   * a directive line emits a newline of its own AND a following `#line`, so
//     the line count of the output tracks the input;
//   * an inactive conditional branch emits blank lines, not nothing;
//   * a macro body's trailing `// comment` is stripped at definition time;
//   * an identifier that is not a macro evaluates to 0 inside #if, per C;
//   * `#use K` is sugar for `#import <K>` plus a `use K;` line.
//
// Differences that are real, and stated rather than hidden:
//
//   * #if arithmetic is i32, not int64_t. xtc has no 64-bit integer; a
//     condition needing more than 32 bits would differ, and nothing in the
//     tree has one.
//   * library (`.so`/`.dylib`) metadata imports are RECORDED, not resolved:
//     the port has no DWARF reader. The oracle used by the differential test
//     runs with no library paths, so both sides agree.
//   * the case-sensitive existence check needs a directory listing, so it uses
//     the host primitive `_xt_file_exists_exact` (Files.existsExact).
//
// Also part of libXcParser: GPLv3 with the GCC Runtime Library Exception,
// version 3.1 (compiler/support/COPYING.RUNTIME). See LICENSING.md.

#import "Foundation.xc"
#import "Files.xc"
#import "Directory.xc"

// The working directory, for import identity (Preprocessor.absPath).
u8* getcwd(u8* buf, u64 size);
#import <MacroDef>

// One open #if / #ifdef / #ifndef.
//
// `taken` is per CHAIN, not per branch: once any arm of an #if/#elif/#else has
// been entered, every later arm is inactive whatever its condition says.
// `parentActive` is captured on push so #elif and #else can re-evaluate without
// walking the stack.
class IfFrame
    {
    bool _active;
    bool _taken;
    bool _parentActive;

    void init(void)
        {
        _active = false;
        _taken = false;
        _parentActive = false;
        }

    static IfFrame* with(bool active, bool taken, bool parentActive)
        {
        IfFrame* f = new IfFrame();
        f._active = active;
        f._taken = taken;
        f._parentActive = parentActive;
        return f;
        }

    bool active(void)
        {
        return _active;
        }
    bool taken(void)
        {
        return _taken;
        }
    bool parentActive(void)
        {
        return _parentActive;
        }
    void setActive(bool v)
        {
        _active = v;
        }
    void setTaken(bool v)
        {
        _taken = v;
        }
    }

    class Preprocessor
    {
    Map* _macros;            // String@ name → MacroDef@
    Set* _expanding;         // macro names currently being expanded (blue paint)
    Set* _imported;          // absolute paths already #imported
    Set* _preludeFiles;      // …and which of them arrived UNDER the prelude
    bool _inPrelude;         // expanding the implicit platform header now
    u32 _sourceDepth;        // preprocessSource recursion (0 = entry file)
    Array* _ifStack;         // of IfFrame@
    Array* _includePaths;    // of String@
    Array* _libraryPaths;    // of String@
    Array* _metadataImports; // of String@ — libraries seen, not text-included
    Map* _libImporters;      // a library seen -> the files that imported it (String@ -> Array of String@, #786)
    Array* _thirdPartyRoots; // of String@ — /opt/xcc/3p and $XCC_3P (see addThirdPartyRoot)
    bool _appleFrameworks;   // macOS/iOS: `#import <F>` may name a system framework
    String* _appleSdk;       // the SDK root, or 0 (then the frameworks on this machine)
    String* _prelude;        // the target's implicit platform header, if any
    String* _autoImport;     // a file imported ahead of the entry file's own text (--par-style=auto: Par.xc), or 0
    String* _tailImport;     // files imported at the end of the entry file, `;`-separated (the small floats' routines), or 0
    Array* _sharedTail;      // building libRuntime: the files it carries for plugin hosts and their plugins (#1853), imported last, or 0
    u32 _sharedFrom;         // …and where in _stdNames the files they brought begin (none before: the count)
    Array* _errors;
    // `#package <ns>` — the host import namespace in force for subsequent
    // BODYLESS declarations (wasm-target.md §6). A STATE directive: it holds
    // until changed. 0 = the default package.
    String* _currentPackage;
    String* _arch;    // of String@
    String* _platformDir; // ios / ios-sim / android: tried before _arch in the third-party tree, or 0
    Array* _libExts;      // the target row's library extensions, in order, or 0 (decided by _arch)
    Array* _warnings; // of String@
    u32 _goal;        // #goal: 0 none, 1 speed, 2 accuracy (the unit's default goal)
    // The standard library (bug 637). `_stdlibDirs` are support/<plat>/lib and
    // support/generic/lib; a file #imported from one of them OUTSIDE the
    // prelude is ambient for the interface, like the prelude, and its name
    // within the directory goes to `stdImports`. A library's own `stdImports`
    // are imported here, as source, where the library is named — read
    // through `_stdImportsOf`, which the front end supplies (the interface
    // readers are not this file's to import).
    Array* _stdlibDirs;   // of String@, canonical
    Array* _stdlibOnly;   // of String@: searched first, and only, by standard-library files' imports (#1794)
    bool _stdReimport;    // the next include is a library's stdImports entry, a standard-library import too
    Set* _stdlibFiles;    // of String@ — canonical keys and #line spellings
    Array* _stdNames;     // of String@ — names within their directory, first-seen order
    Array* _pendingStd;   // of String@ — a newly named library's stdImports, to import
    bool _pendingRuntime; // …and the target's libRuntime first: the library's state is bound to it (#1649)
    callback _stdStateOf String*(String* lib);   // a library's `stdState`, or null
    // Sandboxed (libXcParser's preprocess, #1728): no file is read. An import
    // is the text `_resolver` gives for its name, or an error without one.
    bool _sandboxed;
    callback _resolver String*(String* name, String* from);
    // libRuntime (owner, 2026-11-03): the standard-library files the runtime
    // library is made of (support/generic/lib/Runtime.list). Building it, they
    // are this module's own, exported, not ambient; a client that imported a
    // library PROVIDING them skips their source (the library's interface has
    // their declarations, its code their bodies).
    Set* _runtimeMembers; // of String@ — names within the directory, while building libRuntime, else empty
    Set* _runtimeFiles;   // of String@ — those files' keys and #line spellings (library code all the same)
    Set* _provided;       // of String@ — names an imported library provides
    Set* _requested;      // of String@ — …that this unit imports, directly or through one of them (#1674)
    Map* _runtimeNames;   // String@ spelling -> String@ name, of _runtimeFiles (#1674)
    Array* _lateProvided; // of String@ — …that this unit had read as source before the library was named (#1695)
    Set* _carried;        // of String@ — standard-library files an imported library carries as source (its stdImports)
    Array* _lateCarried;  // of String@ — …that this library had already taken as its own (#1695)
    Set* _runtimeOffer;   // of String@ — what the target's prebuilt libRuntime provides, before it is taken
    Set* _sourceAlso;     // of String@ — provided files this unit reads as source all the same (#566)
    bool _runtimeAllStd;  // building libRuntimeSupport (#278) or an xc library (#1695): every standard-library file is a member
    String* _runtimeName; // the prebuilt runtime library a program takes: Runtime, or RuntimeSupport
    bool _takeRuntimeFirst; // a plugin bundle: import it before anything else (#1696)
    bool _runtimeTaken;   // …and whether this unit has imported it (at the first file it provides)
    callback _providesOf Array*(String* lib);
    // Each standard-library file's name within its directory -> both of its
    // spellings, prelude or not, and the prelude's names: a library's state
    // is shared with its clients by file (stdStateNames in Frontend.xc).
    Map* _stdSpellings;   // String@ -> Array@ of String@
    Array* _preludeNames; // of String@, first-seen order
    callback _stdImportsOf Array*(String* lib);
    // The interface format of a library this compiler cannot read, else -1
    // (the front end supplies it); a library it names is skipped and the
    // search goes on, as the reference's probeLibDirs (owner, 2026-11-02).
    callback _ifaceUnreadable i64(String* lib);
    Array* _skippedLibs;   // of Array@ [path, Number@ format], this search's
    // A library's own #defines (its interface's `defines`), read through
    // `_definesOf` as `_stdImportsOf` is, defined after its stdImports. The
    // file each macro came from decides which a library's interface carries
    // (ownDefines); `<iface>` marks one an imported interface defined.
    callback _definesOf Array*(String* lib);
    Array* _pendingDefines; // of String@
    Map* _macroFiles;       // String@ name -> String@ #line spelling
    String* _defineFile;    // the file of the #define being handled, or null

    void init(void)
        {
        _macros = new Map();
        _expanding = new Set();
        _imported = new Set();
        _preludeFiles = new Set();
        _inPrelude = false;
        _autoImport = (String*)0;
        _tailImport = (String*)0;
        _sharedTail = (Array*)0;
        _sharedFrom = (u32)$FFFFFFFF;
        _sourceDepth = (u32)0;
        _ifStack = new Array();
        _includePaths = new Array();
        _libraryPaths = new Array();
        _metadataImports = new Array();
        _stdlibDirs = new Array();
        _stdlibOnly = new Array();
        _stdlibFiles = new Set();
        _stdSpellings = new Map();
        _preludeNames = new Array();
        _stdNames = new Array();
        _pendingStd = new Array();
        _pendingRuntime = false;
        _stdStateOf = (callback String*(String* lib))0;
        _sandboxed = false;
        _resolver = (callback String*(String* name, String* from))0;
        _stdImportsOf = (callback Array*(String* lib))0;
        _runtimeMembers = new Set();
        _runtimeFiles = new Set();
        _provided = new Set();
        _requested = new Set();
        _runtimeNames = new Map();
        _lateProvided = new Array();
        _carried = new Set();
        _lateCarried = new Array();
        _runtimeOffer = new Set();
        _sourceAlso = new Set();
        _runtimeAllStd = false;
        _runtimeName = String.withCString("Runtime");
        _runtimeTaken = false;
        _providesOf = (callback Array*(String* lib))0;
        _definesOf = (callback Array*(String* lib))0;
        _pendingDefines = new Array();
        _macroFiles = new Map();
        _defineFile = (String*)0;
        _thirdPartyRoots = new Array();
        _appleFrameworks = false;
        _appleSdk = (String*)0;
        _errors = new Array();
        _currentPackage = (String*)0;
        _arch = (String*)0;
        _platformDir = (String*)0;
        _libExts = (Array*)0;
        _warnings = new Array();
        _goal = (u32)0;
        }

    // ── Configuration ────────────────────────────────────────────
    // The target, for the one directive that is target-specific.
    // The target's own directory in the third-party tree (ios, ios-sim,
    // android), tried before the arch's. As the reference's targetPlatformName.
    void setLibExts(Array* e)
        {
        _libExts = e;
        }
    void setPlatformDir(String* p)
        {
        _platformDir = p;
        }
    void setArch(String* a)
        {
        _arch = a;
        }

    void addIncludePath(String* dir)
        {
        _includePaths.add((Object*)dir);
        }
    // A third-party library root: `<root>/<vendor>/<arch>/lib<X>.*`, with the
    // vendor's arch-neutral sources at `<root>/<vendor>/xc`. Probed after the
    // -L directories, as the reference probes it.
    void addThirdPartyRoot(String* dir)
        {
        _thirdPartyRoots.add((Object*)dir);
        }

    // macOS and iOS: a name that is no source file and no library may be a
    // system FRAMEWORK, and `#import <CoreFoundation>` then links it, as
    // `-framework CoreFoundation` does. It is recorded as `framework:<F>` among
    // the library imports; it carries no interface, so what it declares comes
    // from the program's own bodyless prototypes. `sdk` is the SDK root, or 0,
    // when the frameworks of the machine itself are what can be checked.
    void enableAppleFrameworks(String* sdk)
        {
        _appleFrameworks = true;
        _appleSdk = sdk;
        }

    bool probeAppleFramework(String* target)
        {
        if (target.indexOfByte((u8)'.') != String.notFound() || target.indexOfByte((u8)'/') != String.notFound())
            return false;
        bool found = false;
        if (_appleSdk != 0)
            {
            String* tbd = String.withString(_appleSdk);
            tbd.appendCString("/System/Library/Frameworks/");
            tbd.append(target);
            tbd.appendCString(".framework/");
            tbd.append(target);
            tbd.appendCString(".tbd");
            found = Files.existsExact(tbd);
            }
        if (!found)
            {
            String* dir = String.withCString("/System/Library/Frameworks/");
            dir.append(target);
            dir.appendCString(".framework");
            found = Files.existsExact(dir);
            }
        if (!found)
            return false;
        String* marker = String.withCString("framework:");
        marker.append(target);
        for (u32 i = (u32)0; i < _metadataImports.count(); i = i + (u32)1)
            if (((String*)_metadataImports.get(i)).equals(marker))
                return true;
        _metadataImports.add((Object*)marker);
        return true;
        }

    // The digits of `s`, or -1 when it is empty or holds anything else.
    static i32 digitsValue(String* s)
        {
        if (s.byteLength() == (u32)0 || s.byteLength() > (u32)6)
            return (i32)-1;
        i32 v = (i32)0;
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            {
            u8 c = s.byteAt(i);
            if (c < (u8)'0' || c > (u8)'9')
                return (i32)-1;
            v = v * (i32)10 + (i32)(c - (u8)'0');
            }
        return v;
        }

    // A library installed under its ABI version, `lib<X>-<major>-<minor>.<ext>`
    // in `dir`, when there is no `lib<X>.<ext>`: the highest version there. Its
    // load name (install name, soname, DLL name) carries that version, so a
    // program built against one ABI asks the loader for that name and is
    // refused by a library of another, which an unversioned name beside it
    // would have answered (a 1.0 client running on 1.1's tables).
    String* versionedLib(String* dir, String* stem, Array* exts)
        {
        Array* ls = Directory.list(dir);
        if (ls == (Array*)0)
            return (String*)0;
        String* pre = String.withCString("lib");
        pre.append(stem);
        pre.appendCString("-");
        String* best = (String*)0;
        i32 bmaj = (i32)-1;
        i32 bmin = (i32)-1;
        for (u32 k = (u32)0; k < ls.count(); k = k + (u32)1)
            {
            String* n = ((DirEntry*)ls.get(k)).name;
            if (!n.hasPrefix(pre))
                continue;
            for (u32 e = (u32)0; e < exts.count(); e = e + (u32)1)
                {
                String* suf = String.withCString(".");
                suf.append((String*)exts.get(e));
                if (!n.hasSuffix(suf) || n.byteLength() <= pre.byteLength() + suf.byteLength())
                    continue;
                String* mid = n.substringBytes(pre.byteLength(), n.byteLength() - pre.byteLength() - suf.byteLength());
                u32 dash = mid.indexOfByte((u8)'-');
                if (dash == String.notFound())
                    continue;
                i32 maj = Preprocessor.digitsValue(mid.substringBytes((u32)0, dash));
                i32 min = Preprocessor.digitsValue(mid.substringFromByte(dash + (u32)1));
                if (maj < (i32)0 || min < (i32)0)
                    continue;
                if (maj > bmaj || (maj == bmaj && min > bmin))
                    {
                    String* cand = dir.appendingPathComponent(n);
                    if (libUsable(cand))
                        {
                        best = cand;
                        bmaj = maj;
                        bmin = min;
                        }
                    }
                }
            }
        return best;
        }

    // `<X>` from the third-party tree, as the reference finds it: every vendor
    // directory under each root (`<root>/<vendor>/<plat-or-arch>/lib<X>.<ext>`),
    // or the one a qualified `<vendor/X>` names. One vendor = one subtree, with
    // the arch-neutral contract sources once at `<vendor>/xc/`, which join the
    // END of the include path so they can never shadow the standard library. A
    // bare name more than one vendor ships is an error naming them, never an
    // ordering accident. Vendors are tried in name order, as the reference's.
    bool probeThirdParty(String* target, bool isSystemForm, Array* exts, String* filename, u32 line)
        {
        String* qual = (String*)0;
        String* stem = target;
        u32 slash = target.indexOfByte((u8)'/');
        if (isSystemForm && slash != String.notFound())
            {
            qual = target.substringBytes((u32)0, slash);
            stem = target.substringFromByte(slash + (u32)1);
            }
        Array* hits = new Array();
        Array* hitVendors = new Array();
        Array* hitDirs = new Array();
        for (u32 r = (u32)0; r < _thirdPartyRoots.count(); r = r + (u32)1)
            {
            String* root = (String*)_thirdPartyRoots.get(r);
            Array* vendors = new Array();
            if (qual != (String*)0)
                vendors.add((Object*)qual);
            else
                {
                // DirEntry (name, kind): every name, as the reference's
                // listing takes files too (a file has no <plat> under it).
                Array* ls = Directory.list(root);
                for (u32 k = (u32)0; ls != (Array*)0 && k < ls.count(); k = k + (u32)1)
                    vendors.add((Object*)((DirEntry*)ls.get(k)).name);
                }
            // name order (insertion sort: a root holds a handful of vendors)
            for (u32 a = (u32)1; a < vendors.count(); a = a + (u32)1)
                {
                String* v = (String*)vendors.get(a);
                u32 b = a;
                while (b > (u32)0 && ((String*)vendors.get(b - (u32)1)).compare(v) > (i8)0)
                    {
                    vendors.set(b, vendors.get(b - (u32)1));
                    b = b - (u32)1;
                    }
                vendors.set(b, (Object*)v);
                }
            for (u32 vi = (u32)0; vi < vendors.count(); vi = vi + (u32)1)
                {
                String* vendor = (String*)vendors.get(vi);
                // A vendor an earlier root already supplied hides its copy in
                // a later one (the compiler's own <home>/3p before the shared
                // /opt/xcc/3p). As the reference.
                bool seenV = false;
                for (u32 h = (u32)0; h < hitVendors.count(); h = h + (u32)1)
                    if (((String*)hitVendors.get(h)).equals(vendor))
                        seenV = true;
                if (seenV)
                    continue;
                String* vdir = root.appendingPathComponent(vendor);
                Array* dirs = new Array();
                if (_platformDir != (String*)0)
                    dirs.add((Object*)vdir.appendingPathComponent(_platformDir));
                dirs.add((Object*)vdir.appendingPathComponent(_arch));
                String* found = (String*)0;
                for (u32 di = (u32)0; found == (String*)0 && di < dirs.count(); di = di + (u32)1)
                for (u32 e = (u32)0; found == (String*)0 && e < exts.count(); e = e + (u32)1)
                    {
                    String* cand = String.withCString("lib");
                    cand.append(stem);
                    cand.appendCString(".");
                    cand.append((String*)exts.get(e));
                    String* p = ((String*)dirs.get(di)).appendingPathComponent(cand);
                    if (Files.existsExact(p) && libUsable(p))
                        found = p;
                    }
                // Else the library under its ABI version, in the same order.
                for (u32 di = (u32)0; found == (String*)0 && di < dirs.count(); di = di + (u32)1)
                    found = versionedLib((String*)dirs.get(di), stem, exts);
                if (found != (String*)0)
                    {
                    hits.add((Object*)found);
                    hitVendors.add((Object*)vendor);
                    hitDirs.add((Object*)vdir);
                    }
                }
            }
        if (hits.count() > (u32)1)
            {
            String* msg = new String();
            msg.appendCString("'");
            msg.append(stem);
            msg.appendCString("' matches a library from more than one third-party vendor (");
            for (u32 h = (u32)0; h < hitVendors.count(); h = h + (u32)1)
                {
                if (h > (u32)0)
                    msg.appendCString(", ");
                msg.append((String*)hitVendors.get(h));
                }
            msg.appendCString(") \u2014 qualify it, e.g. #import <");
            msg.append((String*)hitVendors.get((u32)0));
            msg.appendCString("/");
            msg.append(stem);
            msg.appendCString(">");
            _error(Preprocessor.positioned(filename, line, msg));
            return true;
            }
        if (hits.count() == (u32)1)
            {
            takeLib((String*)hits.get((u32)0), filename, line);
            String* xc = ((String*)hitDirs.get((u32)0)).appendingPathComponent(String.withCString("xc"));
            if (Files.exists(xc))
                {
                bool have = false;
                for (u32 i = (u32)0; i < _includePaths.count(); i = i + (u32)1)
                    if (((String*)_includePaths.get(i)).equals(xc))
                        have = true;
                if (!have)
                    _includePaths.add((Object*)xc);
                }
            return true;
            }
        return false;
        }
    Array* includePaths(void)
        {
        return _includePaths;
        }

    // For each name in `names`, X.xc when a directory of the include path has
    // it: the file the error for using a class only `class X;` declares
    // names (#1755).
    Map* forwardFiles(Set* names)
        {
        Map* out = new Map();
        if (names == 0)
            return out;
        Array* all = names.allObjects();
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            {
            String* name = (String*)all.get(i);
            String* file = String.withFormat("%s.xc", name.cString());
            for (u32 d = (u32)0; d < _includePaths.count(); d = d + (u32)1)
                if (Files.exists(((String*)_includePaths.get(d)).appendingPathComponent(file)))
                    {
                    out.set((Hashable*)name, (Object*)file);
                    break;
                    }
            }
        return out;
        }
    void addLibraryPath(String* dir)
        {
        _libraryPaths.add((Object*)dir);
        }

    // -D name[=value]; an empty value means "1", as the driver's -D does.
    void define(String* name, String* value)
        {
        String* body = (value == 0) ? String.withCString("1") : value;
        _macros.set((Hashable*)name, (Object*)MacroDef.with(name, (Array*)0, body));
        }

    void defineCString(string name, string value)
        {
        define(String.withCString(name), String.withCString(value));
        }

    Array* errors(void)
        {
        return _errors;
        }
    // Each warning is "<category>\t<file:line:1: warning: text>". The
    // category is what `-Wno-<category>` names; it is empty for `#warning`,
    // which cannot be switched off.
    // The unit's default goal from `#goal speed|accuracy`: 0 none, 1 speed, 2 accuracy.
    u32 goal(void)
        {
        return _goal;
        }
    Array* warnings(void)
        {
        return _warnings;
        }
    // A library is imported ONCE however often it is named (bug 636): two
    // `#use <UXKit>` in one build, or in two files of it, otherwise put its
    // interface in twice and every class of it is a redefinition. The
    // reference keeps a set of the resolved paths for the same reason.
    void noteMetadataImport(String* p)
        {
        for (u32 i = (u32)0; i < _metadataImports.count(); i = i + (u32)1)
            if (((String*)_metadataImports.get(i)).equals(p))
                return;
        _metadataImports.add((Object*)p);
        // A library whose standard-library state is bound to the target's
        // libRuntime (`@libRuntime.<ext>[:<hash>]`: it took the runtime) has
        // this unit take it too, ahead of the library's standard library, so
        // the unit binds that state as the library did. A client that imported
        // no file of the runtime's own kept a copy of everything (#1649).
        callback sf String*(String* lib) = _stdStateOf;
        if (sf && _runtimeOffer.count() > (u32)0)
            {
            String* st = sf(p);
            String* rt = String.withCString("@lib");
            rt.append(_runtimeName);
            rt.appendCString(".");
            if (st != (String*)0 && st.hasPrefix(rt))
                _pendingRuntime = true;
            }
        // …and its standard library, imported as source (bug 637).
        callback f Array*(String* lib) = _stdImportsOf;
        if (f)
            {
            Array* names = f(p);
            for (u32 i = (u32)0; names != (Array*)0 && i < names.count(); i = i + (u32)1)
                {
                _pendingStd.add(names.get(i));
                // A file it carries is not this library's to provide: its
                // state is the imported library's, and this unit binds to it
                // (#1649). One already taken as this library's own is noted,
                // and the front end starts again (#1695).
                String* nm = (String*)names.get(i);
                if (_runtimeAllStd && !_carried.contains((Hashable*)nm) && _runtimeMembers.contains((Hashable*)nm))
                    _lateCarried.add((Object*)nm);
                _carried.add((Hashable*)nm);
                }
            }
        // …and the standard-library files it provides, whose source this unit
        // then skips (libRuntime, an xc library). One this unit has read as
        // source already, before it named the library, is noted: the front
        // end starts again with it provided from the first (#1695).
        callback pv Array*(String* lib) = _providesOf;
        if (pv)
            {
            Array* names = pv(p);
            for (u32 i = (u32)0; names != (Array*)0 && i < names.count(); i = i + (u32)1)
                {
                String* nm = (String*)names.get(i);
                if (!_provided.contains((Hashable*)nm) && readAsSource(nm))
                    _lateProvided.add((Object*)nm);
                _provided.add((Hashable*)nm);
                }
            // …and those of the library whose standard-library state it binds
            // to (`"stdState": "@<owner>"`, beside it), and of that one's, along
            // the chain. The front end imports each owner too
            // (importsWithStateOwners), so the unit uses its copy of those files
            // and reads none of them: a client of the second library of a chain
            // that imported one compiled a copy of its own (#1674). libRuntime
            // is taken as above.
            String* lib = p;
            for (u32 hop = (u32)0; sf && hop < (u32)16; hop = hop + (u32)1)
                {
                String* st = sf(lib);
                if (st == (String*)0 || !st.hasPrefix(String.withCString("@")) || st.byteLength() < (u32)2)
                    break;
                String* on = st.substringFromByte((u32)1);
                u32 colon = on.byteLength();
                while (colon > (u32)0 && on.byteAt(colon - (u32)1) != (u8)':')
                    colon = colon - (u32)1;
                if (colon > (u32)0)
                    on = on.substringBytes((u32)0, colon - (u32)1);
                if (on.hasPrefix(String.withCString("libRuntime.")) || on.hasPrefix(String.withCString("libRuntimeSupport.")))
                    break;
                String* owner = lib.deletingLastPathComponent();
                if (owner.byteLength() > (u32)0)
                    owner.appendCString("/");
                owner.append(on);
                if (!Files.exists(owner))
                    break;
                Array* more = pv(owner);
                for (u32 i = (u32)0; more != (Array*)0 && i < more.count(); i = i + (u32)1)
                    {
                    String* nm = (String*)more.get(i);
                    if (!_provided.contains((Hashable*)nm) && readAsSource(nm))
                        _lateProvided.add((Object*)nm);
                    _provided.add((Hashable*)nm);
                    }
                lib = owner;
                }
            }
        // …and its own #defines, after them.
        callback g Array*(String* lib) = _definesOf;
        if (g)
            {
            Array* ds = g(p);
            for (u32 i = (u32)0; ds != (Array*)0 && i < ds.count(); i = i + (u32)1)
                _pendingDefines.add(ds.get(i));
            }
        }

    // A standard-library file a library provides that this unit imports, and
    // what that file imports in turn, by its `#import "…"` lines: the unit
    // reads none of them, but it sees their declarations in the library's
    // interface, which a library otherwise keeps to itself (#1674).
    void noteRequested(String* nm)
        {
        if (_requested.contains((Hashable*)nm))
            return;
        _requested.add((Hashable*)nm);
        String* text = (String*)0;
        for (u32 d = (u32)0; d < _stdlibDirs.count() && text == (String*)0; d = d + (u32)1)
            {
            String* f = String.withString((String*)_stdlibDirs.get(d));
            f.appendCString("/");
            f.append(nm);
            if (Files.exists(f))
                text = Files.readText(f);
            }
        if (text == (String*)0)
            return;
        Array* names = Preprocessor.quotedImports(text);
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            noteRequested((String*)names.get(i));
        }

    // The files a source's `#import "…"` lines name, in order: a line that
    // starts, after blanks, with `#import` and then a quoted name.
    static Array* quotedImports(String* text)
        {
        Array* out = new Array();
        u32 n = text.byteLength();
        u32 at = (u32)0;
        while (at < n)
            {
            u32 eol = at;
            while (eol < n && text.byteAt(eol) != (u8)10)
                eol = eol + (u32)1;
            u32 p = at;
            while (p < eol && (text.byteAt(p) == (u8)32 || text.byteAt(p) == (u8)9))
                p = p + (u32)1;
            if (p + (u32)7 <= eol && text.substringBytes(p, (u32)7).equals(String.withCString("#import")))
                {
                p = p + (u32)7;
                while (p < eol && (text.byteAt(p) == (u8)32 || text.byteAt(p) == (u8)9))
                    p = p + (u32)1;
                if (p < eol && text.byteAt(p) == (u8)34)
                    {
                    u32 q = p + (u32)1;
                    while (q < eol && text.byteAt(q) != (u8)34)
                        q = q + (u32)1;
                    if (q < eol && q > p + (u32)1)
                        out.add((Object*)text.substringBytes(p + (u32)1, q - p - (u32)1));
                    }
                }
            at = eol + (u32)1;
            }
        return out;
        }

    // Those files, as names (#1674).
    Set* requestedProvided(void)
        {
        return _requested;
        }

    // The name of one of this library's own standard-library files, from a
    // spelling of its path (a declaration's file), or null (#1674).
    String* runtimeFileName(String* spelling)
        {
        if (spelling == (String*)0)
            return (String*)0;
        return (String*)_runtimeNames.get((Hashable*)spelling);
        }

    // Whether this unit has read a standard-library file as source: as one of
    // its own standard library, or as a member of the library it is building.
    bool readAsSource(String* nm)
        {
        if (_runtimeAllStd && _runtimeMembers.contains((Hashable*)nm))
            return true;
        for (u32 i = (u32)0; i < _stdNames.count(); i = i + (u32)1)
            if (((String*)_stdNames.get(i)).equals(nm))
                return true;
        return false;
        }

    // The standard-library files a library provides that this unit had read
    // as source before it named the library (#1695), and those to skip from
    // the start on the pass that follows.
    Array* lateProvided(void)
        {
        return _lateProvided;
        }
    void preProvide(Array* names)
        {
        for (u32 i = (u32)0; names != (Array*)0 && i < names.count(); i = i + (u32)1)
            _provided.add((Hashable*)names.get(i));
        }
    // …and those an imported library carries as source that this library had
    // taken as its own before it named that library, and those to leave as
    // source from the start on the pass that follows.
    Array* lateCarried(void)
        {
        return _lateCarried;
        }
    void preCarry(Array* names)
        {
        for (u32 i = (u32)0; names != (Array*)0 && i < names.count(); i = i + (u32)1)
            _carried.add((Hashable*)names.get(i));
        }

    // No file access (#1728): an import goes to `r` (0: every import is an
    // error). The compiler never sets it.
    void setSandboxed(callback r String*(String* name, String* from))
        {
        _sandboxed = true;
        _resolver = r;
        }

    void setStdStateReader(callback f String*(String* lib))
        {
        _stdStateOf = f;
        }

    void setDefinesReader(callback f Array*(String* lib))
        {
        _definesOf = f;
        }

    void setProvidesReader(callback f Array*(String* lib))
        {
        _providesOf = f;
        }

    // A program: the target's prebuilt libRuntime (on a library path) and
    // what it provides. It is imported where the unit first imports one of
    // those files — a par block's Par.xc, auto or written — and a unit that
    // never does neither reads its interface nor links it.
    void setTakeRuntimeFirst(bool b)
        {
        _takeRuntimeFirst = b;
        }
    // Provided files this unit compiles from source all the same (#566): a
    // program that takes the standard library from libRuntimeSupport keeps
    // FloatPack.xc as source, because a GPU kernel needs its routines'
    // bodies in the program.
    void setSourceAlso(Array* names)
        {
        for (u32 i = (u32)0; names != (Array*)0 && i < names.count(); i = i + (u32)1)
            _sourceAlso.add((Hashable*)names.get(i));
        }
    void offerRuntime(Array* names)
        {
        for (u32 i = (u32)0; names != (Array*)0 && i < names.count(); i = i + (u32)1)
            _runtimeOffer.add((Hashable*)names.get(i));
        }

    // Building libRuntimeSupport (#278): every standard-library file the unit
    // reaches is the module's own, but ParSoftFloat.xc, whose bodies a GPU
    // kernel inlines and which a program therefore compiles as source.
    void setRuntimeAllStd(bool b)
        {
        _runtimeAllStd = b;
        }

    // The standard-library files libRuntimeSupport and an xc library leave as
    // source, which a program compiles itself (with the library's state bound,
    // #1695): ParSoftFloat.xc and MathDet.xc, whose bodies a GPU kernel
    // inlines (xcFdet* for exp, ln, pow and tanh, #2107), and Url.xc, whose
    // fetch takes a block, a type an interface cannot carry yet.
    static bool keepAsSource(String* nm)
        {
        return nm.equals(String.withCString("ParSoftFloat.xc")) || nm.equals(String.withCString("Url.xc"))
            || nm.equals(String.withCString("MathDet.xc"));
        }

    // Which prebuilt runtime a program takes when it imports one of its files
    // (`import <Runtime>` or `import <RuntimeSupport>`).
    void setRuntimeName(String* n)
        {
        _runtimeName = n;
        }

    // Building libRuntime: these standard-library files are the module's own.
    void setRuntimeMembers(Array* names)
        {
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            _runtimeMembers.add((Hashable*)names.get(i));
        }

    // The runtime members this unit took in, sorted: the interface's `provides`.
    // …each under every spelling it was read by (the one `#line` carries,
    // which its declarations have, among them), as spellingsOf gives a kept
    // file's (#1696).
    Array* providedPaths(void)
        {
        return _runtimeFiles.allObjects();
        }

    Array* providedFiles(void)
        {
        Array* out = new Array();
        Array* all = _runtimeMembers.allObjects();
        for (u32 i = (u32)0; i < all.count(); i = i + (u32)1)
            {
            String* nm = (String*)all.get(i);
            for (u32 d = (u32)0; d < _stdlibDirs.count(); d = d + (u32)1)
                {
                String* key = String.withString((String*)_stdlibDirs.get(d));
                key.appendCString("/");
                key.append(nm);
                if (_runtimeFiles.contains((Hashable*)key))
                    {
                    out.add((Object*)nm);
                    break;
                    }
                }
            }
        out.sort();
        return out;
        }

    // The macros this unit's own files define, each as the text of its
    // #define (`NAME body`, `NAME(a, b) body`), sorted: what a library's
    // interface carries (`defines`). Not the standard library's or the
    // prelude's, not -D's, and not those an imported interface defined. As
    // the reference's ownDefines.
    Array* ownDefines(void)
        {
        Set* lib = libraryFiles();
        Array* out = new Array();
        Array* names = _macros.allKeys();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* name = (String*)names.get(i);
            String* f = (String*)_macroFiles.get((Hashable*)name);
            // libRuntime's own files are the module's: their macros go with it.
            if (f == (String*)0 || f.byteLength() == (u32)0 || f.equals(String.withCString("<iface>"))
                || (lib.contains((Hashable*)f) && !_runtimeFiles.contains((Hashable*)f)))
                continue;
            out.add((Object*)macroText(name));
            }
        out.sort();
        return out;
        }

    // The macros the files `files` (by spelling) define, as ownDefines writes
    // them: a standard-library file's, for the library's `bindableDecls`, so a
    // client that takes the file from the library has them too (#1762).
    Array* definesIn(Set* files)
        {
        Array* out = new Array();
        Array* names = _macros.allKeys();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* name = (String*)names.get(i);
            String* f = (String*)_macroFiles.get((Hashable*)name);
            if (f == (String*)0 || f.byteLength() == (u32)0 || f.equals(String.withCString("<iface>")))
                continue;
            if (files.contains((Hashable*)f) || files.contains((Hashable*)Preprocessor.canonPath(Preprocessor.absPath(f))))
                out.add((Object*)macroText(name));
            }
        out.sort();
        return out;
        }

    // A macro as an interface's `defines` holds it: `NAME(params) body`.
    String* macroText(String* name)
        {
        MacroDef* d = (MacroDef*)_macros.get((Hashable*)name);
        String* t = String.withString(name);
        if (d.params() != (Array*)0)
            {
            t.appendCString("(");
            for (u32 k = (u32)0; k < d.params().count(); k = k + (u32)1)
                {
                if (k > (u32)0)
                    t.appendCString(", ");
                t.append((String*)d.params().get(k));
                }
            t.appendCString(")");
            }
        if (d.body() != (String*)0 && d.body().byteLength() > (u32)0)
            {
            t.appendCString(" ");
            t.append(d.body());
            }
        return t;
        }

    void addStdlibOnlyPath(String* d)
        {
        _stdlibOnly.add((Object*)d);
        }
    void addStdlibDir(String* d)
        {
        // Anchored like the import keys it is a prefix of (absPath).
        _stdlibDirs.add((Object*)Preprocessor.canonPath(Preprocessor.absPath(d)));
        }
    void setStdImportsReader(callback f Array*(String* lib))
        {
        _stdImportsOf = f;
        }
    void setIfaceVersionReader(callback f i64(String* lib))
        {
        _ifaceUnreadable = f;
        }

    // A library found at p is usable unless its interface is in a format this
    // compiler does not read; then it is noted, for the warning, and skipped.
    bool libUsable(String* p)
        {
        callback f i64(String* lib) = _ifaceUnreadable;
        if (!f)
            return true;
        i64 v = f(p);
        if (v < (i64)0)
            return true;
        if (_skippedLibs == (Array*)0)
            _skippedLibs = new Array();
        Array* e = new Array();
        e.add((Object*)p);
        e.add((Object*)Number.withI64(v));
        _skippedLibs.add((Object*)e);
        return false;
        }

    // The library a search settled on, with a warning for each copy it passed
    // over. As the reference.
    void takeLib(String* p, String* filename, u32 line)
        {
        // Who asked for it (#786): a library only the standard library's own
        // files import is the runtime's business, not the program's.
        if (_libImporters == (Map*)0)
            _libImporters = new Map();
        Array* by = (Array*)_libImporters.get((Hashable*)p);
        if (by == (Array*)0)
            {
            by = new Array();
            _libImporters.set((Hashable*)p, (Object*)by);
            }
        if (filename != (String*)0)
            by.add((Object*)filename);
        for (u32 i = (u32)0; _skippedLibs != (Array*)0 && i < _skippedLibs.count(); i = i + (u32)1)
            {
            Array* e = (Array*)_skippedLibs.get(i);
            String* m = String.withCString("'");
            m.append((String*)e.get((u32)0));
            m.appendFormat("' carries interface format v%lld, which this compiler does not read: skipped, using '",
                           ((Number*)e.get((u32)1)).asI64());
            m.append(p);
            m.appendCString("'");
            _warn("", Preprocessor.positionedAs(filename, line, "warning", m));
            }
        _skippedLibs = (Array*)0;
        noteMetadataImport(p);
        }
    // The prelude's files and the standard library's: what the interface
    // does not export (bug 637).
    Set* ambientFiles(void)
        {
        return _preludeFiles.unionWith(_stdlibFiles);
        }
    // The standard-library files imported outside the prelude, by name within
    // their directory, sorted — the interface's `stdImports`.
    Array* stdImports(void)
        {
        Array* out = new Array();
        for (u32 i = (u32)0; i < _stdNames.count() && i < _sharedFrom; i = i + (u32)1)
            out.add(_stdNames.get(i));
        out.sort();
        return out;
        }
    // Building libRuntime: the files it carries for plugin hosts and their
    // plugins alone (setSharedTail, #1853), and those they brought that it did
    // not carry already. Not stdImports: a client that names libRuntime does
    // not import them, and binds them only as a plugin host or a plugin does.
    void setSharedTail(Array* names)
        {
        _sharedTail = names;
        }
    Array* sharedImports(void)
        {
        Array* out = new Array();
        for (u32 i = _sharedFrom; i < _stdNames.count(); i = i + (u32)1)
            out.add(_stdNames.get(i));
        out.sort();
        return out;
        }
    // The name of shared file `path` (one of sharedImports'), or 0.
    String* sharedFileName(String* path)
        {
        if (path == (String*)0)
            return (String*)0;
        Array* sh = sharedImports();
        for (u32 i = (u32)0; i < sh.count(); i = i + (u32)1)
            {
            Array* sp = spellingsOf((String*)sh.get(i));
            for (u32 j = (u32)0; j < sp.count(); j = j + (u32)1)
                if (((String*)sp.get(j)).equals(path))
                    return (String*)sh.get(i);
            }
        return (String*)0;
        }

    // The files that imported library p (takeLib), or 0.
    Array* importersOf(String* p)
        {
        return _libImporters != (Map*)0 ? (Array*)_libImporters.get((Hashable*)p) : (Array*)0;
        }

    // The library search path (-L), in order.
    Array* libraryPaths(void)
        {
        return _libraryPaths;
        }

    Array* metadataImports(void)
        {
        return _metadataImports;
        }

    void setPrelude(String* p)
        {
        _prelude = p;
        }
    // A standard-library file the entry file imports as if its first line
    // named it: --par-style=auto's runtime, when the program wraps a loop and did
    // not import it. An ordinary import, not the prelude: nothing ambient.
    void setAutoImport(String* p)
        {
        _autoImport = p;
        }
    // Standard-library files the entry file imports at its end: the small
    // floats' routines (FloatPack.xc, FloatPackKinds.xc), which the front end
    // asks for when sema finds the program uses a small float. As the
    // reference's tailImport.
    void setTailImport(String* p)
        {
        _tailImport = p;
        }
    // The tail import for sema's packRoutines bits (1 FloatPack.xc, 2
    // FloatPackKinds.xc, 4 TensorMx.xc).
    static String* packTailImport(u32 routines)
        {
        String* r = String.withCString("");
        if ((routines & (u32)1) != 0)
            r.appendCString("FloatPack.xc");
        if ((routines & (u32)2) != 0)
            {
            if (r.byteLength() > (u32)0)
                r.appendCString(";");
            r.appendCString("FloatPackKinds.xc");
            }
        if ((routines & (u32)4) != 0)
            {
            if (r.byteLength() > (u32)0)
                r.appendCString(";");
            r.appendCString("TensorMx.xc");
            }
        return r;
        }
    void addAutoImport(String* p)
        {
        if (_autoImport == (String*)0)
            _autoImport = String.withString(p);
        else
            {
            String* both = String.withString(_autoImport);
            both.appendCString(";");
            both.append(p);
            _autoImport = both;
            }
        }
    // Every standard-library and prelude file this unit imported, in both
    // spellings (the canonical key and the #line form the tokens carry):
    // --par-style=auto leaves loops in these alone. As the reference's libraryFiles.
    Set* libraryFiles(void)
        {
        Set* all = new Set();
        Array* p = _preludeFiles.allObjects();
        for (u32 i = (u32)0; i < p.count(); i = i + (u32)1)
            all.add((Hashable*)p.get(i));
        Array* l = _stdlibFiles.allObjects();
        for (u32 i = (u32)0; i < l.count(); i = i + (u32)1)
            all.add((Hashable*)l.get(i));
        Array* r = _runtimeFiles.allObjects();
        for (u32 i = (u32)0; i < r.count(); i = i + (u32)1)
            all.add((Hashable*)r.get(i));
        return all;
        }
    Set* preludeFiles(void)
        {
        return _preludeFiles;
        }

    // A standard-library file's name within its directory, or null.
    String* stdNameOf(String* key)
        {
        for (u32 i = (u32)0; i < _stdlibDirs.count(); i = i + (u32)1)
            {
            String* pre = String.withString((String*)_stdlibDirs.get(i));
            pre.appendCString("/");
            if (key.hasPrefix(pre))
                return key.substringFromByte(pre.byteLength());
            }
        return (String*)0;
        }
    void noteSpellings(String* name, String* key, String* foundPath)
        {
        Array* sp = (Array*)_stdSpellings.get((Hashable*)name);
        if (sp == (Array*)0)
            {
            sp = new Array();
            _stdSpellings.set((Hashable*)name, (Object*)sp);
            }
        sp.add((Object*)String.withString(key));
        sp.add((Object*)String.withString(foundPath));
        }
    // The prelude's files by name within their directory.
    Array* preludeNames(void)
        {
        return _preludeNames;
        }
    // Both spellings of a standard-library file this unit imported, by name;
    // empty when it imported no such file.
    Array* spellingsOf(String* name)
        {
        Array* sp = (Array*)_stdSpellings.get((Hashable*)name);
        return sp == (Array*)0 ? new Array() : sp;
        }
    // …and of one this library build compiles as its own (#1695): every
    // spelling of the file, read either way, so state bound to a library that
    // carries it is matched however the unit read it (#1696).
    Array* allSpellingsOf(String* name)
        {
        Array* out = new Array();
        out.addAll(spellingsOf(name));
        Array* keys = _runtimeNames.allKeys();
        for (u32 i = (u32)0; i < keys.count(); i = i + (u32)1)
            if (((String*)_runtimeNames.get((Hashable*)keys.get(i))).equals(name))
                out.add(keys.get(i));
        return out;
        }
    Array* stdlibDirs(void)
        {
        return _stdlibDirs;
        }

    // Two spellings of one directory have to compare EQUAL, or a file living in
    // a library directory is not recognised as living there and its own
    // neighbours get searched first. `support/generic/lib/Object.xc` would then
    // pick up the neighbouring `Platform.xc` instead of the TARGET's — which is
    // exactly the head start the library rule exists to withhold. The driver
    // spells its search paths `./support/<plat>/lib` and a file's own directory
    // comes back as `support/<plat>/lib`, so the two differ by a prefix and
    // nothing else. (The original standardises the path; this handles the
    // leading `./`, an embedded `/./`, a doubled `/` and a trailing one, which
    // is every spelling the driver can produce.)
    // A relative path anchored at the working directory, so a file reached as
    // `support/generic/lib/Coder.xc` (an -I path) and as
    // `/home/.../support/generic/lib/Coder.xc` (the library root, which the
    // driver now finds from the binary's own absolute path) is ONE file for
    // the once-only check. Compared as spelled, Coder.xc was imported twice
    // and its second copy failed to compile (#61's gate, 2026-11-04). As the
    // reference, which anchors at the cwd before standardising.
    static String* absPath(String* p)
        {
        if (p == 0 || p.byteLength() == (u32)0)
            return p;
        if (p.byteAt((u32)0) == (u8)'/' || p.byteAt((u32)0) == (u8)'\\')
            return p;
        if (p.byteLength() > (u32)1 && p.byteAt((u32)1) == (u8)':')
            return p;   // C:\... on Windows
        u8 buf[4096];
        if (getcwd(&buf[0], (u64)4096) == (u8*)0)
            return p;
        String* d = String.withCString(&buf[0]);
        d.appendByte((u8)'/');
        d.append(p);
        return d;
        }

    // Two spellings of one file, after absPath and canonPath (#1241).
    static bool sameFile(String* a, String* b)
        {
        if (a == 0 || b == 0)
            return false;
        return Preprocessor.canonPath(Preprocessor.absPath(a)).equals(Preprocessor.canonPath(Preprocessor.absPath(b)));
        }
    // An import candidate: it exists, and it is not the importing file.
    static bool usableCand(String* p, String* importer)
        {
        return Files.existsExact(p) && !Preprocessor.sameFile(p, importer);
        }

    static String* canonPath(String* p)
        {
        if (p == 0)
            return String.withCString("");
        String* out = String.withCString("");
        u32 i = (u32)0;
        while (i + (u32)1 < p.byteLength() && p.byteAt(i) == (u8)'.' && p.byteAt(i + (u32)1) == (u8)'/')
            i = i + (u32)2;
        while (i < p.byteLength())
            {
            u8 c = p.byteAt(i);
            if (c == (u8)'/')
                {
                // Collapse `//` and drop `/./`.
                while (i + (u32)1 < p.byteLength() && p.byteAt(i + (u32)1) == (u8)'/')
                    i = i + (u32)1;
                while (i + (u32)2 < p.byteLength() && p.byteAt(i + (u32)1) == (u8)'.' && p.byteAt(i + (u32)2) == (u8)'/')
                    i = i + (u32)2;
                // trailing /
                if (i + (u32)1 >= p.byteLength())
                    {
                    i = i + (u32)1;
                    continue;
                    }
                }
            out.appendByte(c);
            i = i + (u32)1;
            }
        // An absolute path's `..` takes away the component before it, as the
        // private build's standardised keys do: support/../../frameworks/
        // crypto/lib (the driver's spelling of the Crypto framework's files,
        // #1794) and an -I of the same directory are one key. A relative
        // path keeps its `..`.
        if (out.byteLength() > (u32)0 && out.byteAt((u32)0) == (u8)'/' && out.contains(String.withCString("/..")))
            {
            Array* parts = new Array();
            u32 at = (u32)1;
            while (at <= out.byteLength())
                {
                u32 end = at;
                while (end < out.byteLength() && out.byteAt(end) != (u8)'/')
                    end = end + (u32)1;
                String* part = out.substringBytes(at, end - at);
                if (part.equals(String.withCString("..")))
                    {
                    if (parts.count() > (u32)0)
                        parts.removeLast();
                    }
                else if (part.byteLength() > (u32)0)
                    parts.add((Object*)part);
                at = end + (u32)1;
                }
            String* r = String.withCString("");
            for (u32 k = (u32)0; k < parts.count(); k = k + (u32)1)
                {
                r.appendByte((u8)'/');
                r.append((String*)parts.get(k));
                }
            if (r.byteLength() == (u32)0)
                r.appendByte((u8)'/');
            return r;
            }
        return out;
        }

    void _error(String* msg)
        {
        _errors.add((Object*)msg);
        }

    // `file:line:1: error: msg` when the line is known, `file: error: msg`
    // when it is not (a synthesised prelude include has no line).
    static String* positioned(String* filename, u32 line, String* msg)
        {
        return Preprocessor.positionedAs(filename, line, "error", msg);
        }

    // The same, labelled `kind` ("error" or "warning").
    static String* positionedAs(String* filename, u32 line, string kind, String* msg)
        {
        String* out = String.withString(filename);
        if (line != (u32)0)
            {
            out.appendByte((u8)':');
            out.append(String.withU32(line));
            out.appendCString(":1");
            }
        out.appendCString(": ");
        out.appendCString(kind);
        out.appendCString(": ");
        out.append(msg);
        return out;
        }
    void _warn(string category, String* msg)
        {
        String* w = String.withCString(category);
        w.appendByte((u8)9);
        w.append(msg);
        _warnings.add((Object*)w);
        }

    // ── Entry points ─────────────────────────────────────────────
    String* preprocessFile(String* path)
        {
        String* src = Files.readText(path);
        if (src == 0)
            {
            _error(String.withCString("cannot read file"));
            return (String*)0;
            }
        return preprocessSource(src, path);
        }

    // ── Comments ─────────────────────────────────────────────────
    // Stripped BEFORE any directive or macro processing, so `// #import <X>`
    // really is commented out. Newlines inside a block comment are kept and
    // everything else becomes a space, so line numbering is untouched — and the
    // pass knows about string and character literals, so a "// not a comment"
    // inside a string survives.
    String* stripComments(String* src, String* filename)
        {
        String* out = String.withCString("");
        out.reserve(src.byteLength());
        u32 i = (u32)0;
        u32 n = src.byteLength();
        u8* b = src.cString();
        bool inBlock = false;
        bool inString = false;
        bool inChar = false;
        // Comments do NOT nest — the FIRST `*/` closes, as in C. Both ways of
        // getting that wrong used to be silent: a `/*` inside the comment was
        // blanked like any other text, so the author's intended closer ended it
        // early and their prose reached the parser as CODE; and an unterminated
        // comment ran to end-of-input, swallowing the rest of the file.
        bool warnedNested = false;

        while (i < n)
            {
            u8 c = b[i];
            u8 next = (i + (u32)1 < n) ? b[i + (u32)1] : (u8)0;

            if (inBlock)
                {
                if (c == (u8)'*' && next == (u8)'/')
                    {
                    out.appendCString("  ");
                    i = i + (u32)2;
                    inBlock = false;
                    }
                else
                    {
                    if (!warnedNested && c == (u8)'/' && next == (u8)'*')
                        {
                        // Once per comment: a run of them is one mistake.
                        u32 line = (u32)1;
                        for (u32 k = (u32)0; k < i; k = k + (u32)1)
                            if (b[k] == (u8)10)
                                line = line + (u32)1;
                        _warn("comment", Preprocessor.positionedAs(filename, line, "warning",
                            String.withCString("'/*' within a block comment \u2014 comments do not nest, "
                                               "so the first '*/' ends it")));
                        warnedNested = true;
                        }
                    out.appendByte((c == (u8)10) ? c : (u8)32);
                    i = i + (u32)1;
                    }
                continue;
                }

            if (inString)
                {
                out.appendByte(c);
                // backslash
                if (c == (u8)92 && i + (u32)1 < n)
                    {
                    out.appendByte(next);
                    i = i + (u32)2;
                    continue;
                    }
                if (c == (u8)34)
                    inString = false;
                i = i + (u32)1;
                continue;
                }

            if (inChar)
                {
                out.appendByte(c);
                if (c == (u8)92 && i + (u32)1 < n)
                    {
                    out.appendByte(next);
                    i = i + (u32)2;
                    continue;
                    }
                if (c == (u8)39)
                    inChar = false;
                i = i + (u32)1;
                continue;
                }

            if (c == (u8)'/' && next == (u8)'/')
                {
                while (i < n && b[i] != (u8)10)
                    i = i + (u32)1;
                continue;
                }
            if (c == (u8)'/' && next == (u8)'*')
                {
                inBlock = true;
                warnedNested = false;
                out.appendCString("  ");
                i = i + (u32)2;
                continue;
                }
            if (c == (u8)34)
                {
                inString = true;
                out.appendByte(c);
                i = i + (u32)1;
                continue;
                }
            if (c == (u8)39)
                {
                inChar = true;
                out.appendByte(c);
                i = i + (u32)1;
                continue;
                }

            out.appendByte(c);
            i = i + (u32)1;
            }
        // Running off the end still inside a block comment swallowed the rest
        // of the file silently. Checked HERE — `inBlock` is this function's,
        // and the check had been appended to canonPath(), where the name does
        // not exist and the file therefore did not compile at all.
        if (inBlock)
            _error(String.withCString("unterminated block comment - no closing '*/'"));
        return out;
        }

    // ── The main pass ────────────────────────────────────────────
    String* preprocessSource(String* source, String* filename)
        {
        // Re-entrant: an #import recurses into this. A parent file's open #if
        // legitimately spans the included file, so the "unterminated #if" check
        // compares against the depth AT ENTRY, not against zero.
        u32 entryIfDepth = _ifStack.count();
        // The TOP-LEVEL file joins the once-only set, so an import cycle that
        // leads back to it (Object.xc -> String.xc -> CharacterSet.xc ->
        // Object.xc) hits the once-only check instead of re-including the
        // entry file mid-cycle (which defined every class in it twice).
        // Depth-guarded: included files are registered at their import site,
        // and a plain #include must stay re-includable.
        if (_sourceDepth == (u32)0 && filename != (String*)0 && filename.byteLength() > (u32)0)
            _imported.add((Hashable*)Preprocessor.canonPath(Preprocessor.absPath(filename)));
        _sourceDepth = _sourceDepth + (u32)1;

        String* stripped = stripComments(source, filename);

        // Join continuation lines, remembering each joined line's ORIGINAL
        // number so the emitted #line directives stay truthful.
        Array* rawLines = stripped.splitOnByte((u8)10);
        Array* lines = new Array();
        Array* origins = new Array();
        String* pending = (String*)0;
        u32 origLine = (u32)0;
        u32 pendingStart = (u32)0;

        for (u32 li = (u32)0; li < rawLines.count(); li = li + (u32)1)
            {
            String* rawLine = (String*)rawLines.get(li);
            origLine = origLine + (u32)1;
            String* trimmed = rawLine.trimmed();
            if (trimmed.byteLength() > (u32)0 && trimmed.byteAt(trimmed.byteLength() - (u32)1) == (u8)92)
                {
                String* withoutSlash = trimmed.substringBytes((u32)0, trimmed.byteLength() - (u32)1);
                if (pending != 0)
                    {
                    pending.append(withoutSlash);
                    }
                else
                    {
                    pending = String.withString(withoutSlash);
                    pendingStart = origLine;
                    }
                }
            else
                {
                if (pending != 0)
                    {
                    pending.append(rawLine);
                    lines.add((Object*)pending);
                    origins.add((Object*)Number.with(pendingStart));
                    pending = (String*)0;
                    }
                else
                    {
                    lines.add((Object*)rawLine);
                    origins.add((Object*)Number.with(origLine));
                    }
                }
            }
        if (pending != 0)
            {
            lines.add((Object*)pending);
            origins.add((Object*)Number.with(pendingStart));
            }

        String* output = String.withCString("");
        output.appendFormat("#line 1 \"%s\"\n", filename.cString());
        u32 lastEmittedLine = (u32)1;

        // The implicit platform PRELUDE: the target's system-dependent header,
        // imported before the source names anything, so a program stays
        // platform-agnostic and still reaches the native API. It is imported
        // ONCE — this runs for every included file too, and `#import` already
        // dedups by resolved path, so every attempt after the first is a
        // no-op. The #line is reset afterwards so the user's line numbers are
        // unaffected by it.
        if (_prelude != 0 && _prelude.byteLength() > (u32)0)
            {
            String* d = String.withCString("import \"");
            d.append(_prelude);
            d.appendCString("\"");
            // Save and restore rather than set and clear: this runs for every
            // included file, and a nested (no-op) prelude block must not clear
            // the flag while the OUTER one is still expanding.
            bool savedInPrelude = _inPrelude;
            _inPrelude = true;
            handleInclude(d, filename, (u32)0, output, true);
            _inPrelude = savedInPrelude;
            output.appendFormat("#line 1 \"%s\"\n", filename.cString());
            }
        // A plugin bundle takes libRuntime first (#1696), at the head of the
        // entry file, as a program takes it at the first file it provides.
        if (_takeRuntimeFirst && !_runtimeTaken && _runtimeName != (String*)0 && _sourceDepth == (u32)1)
            {
            _runtimeTaken = true;
            String* imp = String.withCString("import <");
            imp.append(_runtimeName);
            imp.appendCString(">");
            handleInclude(imp, filename, (u32)0, output, true);
            output.appendFormat("#line 1 \"%s\"\n", filename.cString());
            }
        // The auto-import, once, at the head of the entry file (cleared first:
        // the imported file is preprocessed through here too).
        // Several, separated by `;` (--par-style=auto's Par.xc, a checked build's
        // Checked.xc), each in turn.
        if (_autoImport != (String*)0 && _sourceDepth == (u32)1)
            {
            Array* names = _autoImport.splitOnByte((u8)';');
            _autoImport = (String*)0;
            for (u32 k = (u32)0; k < names.count(); k = k + (u32)1)
                {
                String* nm = (String*)names.get(k);
                if (nm.byteLength() == (u32)0)
                    continue;
                String* d = String.withCString("import \"");
                d.append(nm);
                d.appendCString("\"");
                handleInclude(d, filename, (u32)0, output, true);
                }
            output.appendFormat("#line 1 \"%s\"\n", filename.cString());
            }

        for (u32 i = (u32)0; i < lines.count(); i = i + (u32)1)
            {
            String* rawLine = (String*)lines.get(i);
            Number* ln = (Number*)origins.get(i);
            u32 thisOrigLine = ln.asU32();
            String* line = rawLine.trimmed();

            bool currentlyActive = conditionalActive();

            if (line.byteLength() > (u32)0 && line.byteAt((u32)0) == (u8)'#')
                {
                // Conditional directives always run: they mutate the if-stack
                // and decide what "active" means from here on. Everything else
                // is skipped inside an inactive branch.
                bool isCond = isConditionalDirective(line);
                if (currentlyActive || isCond)
                    {
                    processDirective(line, filename, thisOrigLine, output);
                    }
                else
                    {
                    output.appendByte((u8)10);
                    }
                u32 nextOrigLine = thisOrigLine + (u32)1;
                if (i + (u32)1 < origins.count())
                    {
                    Number* nx = (Number*)origins.get(i + (u32)1);
                    nextOrigLine = nx.asU32();
                    }
                output.appendFormat("#line %lu \"%s\"\n", nextOrigLine, filename.cString());
                lastEmittedLine = nextOrigLine;
                }
            else if (!currentlyActive)
                {
                output.appendByte((u8)10);
                lastEmittedLine = thisOrigLine + (u32)1;
                }
            else
                {
                if (thisOrigLine != lastEmittedLine)
                    {
                    output.appendFormat("#line %lu \"%s\"\n", thisOrigLine, filename.cString());
                    }
                output.append(expandMacrosInText(rawLine));
                output.appendByte((u8)10);
                lastEmittedLine = thisOrigLine + (u32)1;
                }
            }

        if (_ifStack.count() > entryIfDepth)
            _error(String.withCString("unterminated #if / #ifdef block"));
        // The small floats' routines, when the front end asks for them (sema
        // found the program uses a small float): at the end of the entry file.
        if (_sourceDepth == 1 && _tailImport != (String*)0 && _tailImport.byteLength() > (u32)0)
            {
            Array* tails = _tailImport.splitOnByte((u8)';');
            _tailImport = (String*)0;
            for (u32 ti = (u32)0; ti < tails.count(); ti = ti + (u32)1)
                {
                String* tn = (String*)tails.get(ti);
                if (tn.byteLength() == (u32)0)
                    continue;
                String* d = String.withCString("import \"");
                d.append(tn);
                d.appendCString("\"");
                handleInclude(d, filename, lines.count(), output, true);
                }
            }
        // …and, building libRuntime, the files it carries for plugin hosts and
        // their plugins, after everything else, so the ones they bring are told
        // from the rest (sharedImports).
        if (_sourceDepth == 1 && _sharedTail != (Array*)0)
            {
            Array* sh = _sharedTail;
            _sharedTail = (Array*)0;
            _sharedFrom = _stdNames.count();
            for (u32 si = (u32)0; si < sh.count(); si = si + (u32)1)
                {
                String* d = String.withCString("import \"");
                d.append((String*)sh.get(si));
                d.appendCString("\"");
                handleInclude(d, filename, lines.count(), output, true);
                }
            }
        _sourceDepth = _sourceDepth - (u32)1;
        return output;
        }

    // ── Conditional state ────────────────────────────────────────
    bool conditionalActive(void)
        {
        if (_ifStack.count() == (u32)0)
            return true;
        IfFrame* f = (IfFrame*)_ifStack.last();
        return f.active();
        }

    bool isConditionalDirective(String* line)
        {
        String* body = line.substringFromByte((u32)1).trimmed();
        if (Preprocessor._sameCString(body, "else"))
            return true;
        if (Preprocessor._sameCString(body, "endif"))
            return true;
        if (Preprocessor._sameCString(body, "if"))
            return true;
        if (Preprocessor._sameCString(body, "ifdef"))
            return true;
        if (Preprocessor._sameCString(body, "ifndef"))
            return true;
        if (Preprocessor._sameCString(body, "elif"))
            return true;
        if (Preprocessor._hasCPrefix(body, "if "))
            return true;
        if (Preprocessor._hasCPrefix(body, "if("))
            return true;
        if (Preprocessor._hasCPrefix(body, "ifdef "))
            return true;
        if (Preprocessor._hasCPrefix(body, "ifndef "))
            return true;
        if (Preprocessor._hasCPrefix(body, "elif "))
            return true;
        if (Preprocessor._hasCPrefix(body, "elif("))
            return true;
        if (Preprocessor._hasCPrefix(body, "else "))
            return true;
        if (Preprocessor._hasCPrefix(body, "endif "))
            return true;
        return false;
        }

    void pushIf(bool cond)
        {
        bool parentActive = true;
        if (_ifStack.count() > (u32)0)
            {
            IfFrame* top = (IfFrame*)_ifStack.last();
            parentActive = top.active();
            }
        bool active = parentActive && cond;
        _ifStack.add((Object*)IfFrame.with(active, active, parentActive));
        }

    void applyElif(String* expr)
        {
        if (_ifStack.count() == (u32)0)
            {
            _error(String.withCString("#elif without matching #if"));
            return;
            }
        IfFrame* f = (IfFrame*)_ifStack.last();
        if (!f.parentActive() || f.taken())
            {
            f.setActive(false);
            return;
            }
        i64 v = evaluateIfExpression(expr);
        f.setActive(v != (i32)0);
        f.setTaken(f.active());
        }

    void applyElse(void)
        {
        if (_ifStack.count() == (u32)0)
            {
            _error(String.withCString("#else without matching #if"));
            return;
            }
        IfFrame* f = (IfFrame*)_ifStack.last();
        if (!f.parentActive() || f.taken())
            {
            f.setActive(false);
            return;
            }
        f.setActive(true);
        f.setTaken(true);
        }

    // ── #if expression evaluation ────────────────────────────────
    // `defined X` resolves BEFORE macro expansion, so its argument is not
    // substituted away; every identifier still standing afterwards is 0, per C.
    // In 64 bits, as C's intmax_t, with anything left after the expression
    // reported (#279). As the reference.
    i64 evaluateIfExpression(String* expr)
        {
        String* e = resolveDefinedIn(expr);
        e = expandMacrosInText(e);
        e = substituteUndefinedIdentifiers(e);

        u32 p[1];
        p[0] = (u32)0;
        i64 v = _parseLogicalOr(e, &p[0]);
        _skipSpaces(e, &p[0]);
        if (p[0] < e.byteLength())
            {
            String* m = String.withCString("trailing tokens in #if expression: '");
            m.append(e.substringFromByte(p[0]));
            m.appendCString("'");
            _error(m);
            }
        return v;
        }

    String* resolveDefinedIn(String* expr)
        {
        String* out = String.withCString("");
        u32 i = (u32)0;
        u32 len = expr.byteLength();
        while (i < len)
            {
            u8 c = expr.byteAt(i);
            bool isDefined = false;
            if (c == (u8)'d' && i + (u32)7 <= len)
                {
                String* word = expr.substringBytes(i, (u32)7);
                bool leftOK = (i == (u32)0) || !Preprocessor.isIdentChar(expr.byteAt(i - (u32)1));
                bool rightOK = (i + (u32)7 >= len) || !Preprocessor.isIdentChar(expr.byteAt(i + (u32)7));
                isDefined = Preprocessor._sameCString(word, "defined") && leftOK && rightOK;
                }
            if (!isDefined)
                {
                out.appendByte(c);
                i = i + (u32)1;
                continue;
                }

            i = i + (u32)7;
            while (i < len && (expr.byteAt(i) == (u8)32 || expr.byteAt(i) == (u8)9))
                i = i + (u32)1;
            bool paren = (i < len && expr.byteAt(i) == (u8)'(');
            if (paren)
                {
                i = i + (u32)1;
                while (i < len && (expr.byteAt(i) == (u8)32 || expr.byteAt(i) == (u8)9))
                    i = i + (u32)1;
                }
            String* name = String.withCString("");
            while (i < len && Preprocessor.isIdentChar(expr.byteAt(i)))
                {
                name.appendByte(expr.byteAt(i));
                i = i + (u32)1;
                }
            if (paren)
                {
                while (i < len && (expr.byteAt(i) == (u8)32 || expr.byteAt(i) == (u8)9))
                    i = i + (u32)1;
                if (i < len && expr.byteAt(i) == (u8)')')
                    i = i + (u32)1;
                }
            out.appendCString(_macros.contains((Hashable*)name) ? "1" : "0");
            }
        return out;
        }

    String* substituteUndefinedIdentifiers(String* expr)
        {
        String* out = String.withCString("");
        u32 i = (u32)0;
        u32 len = expr.byteLength();
        while (i < len)
            {
            u8 c = expr.byteAt(i);
            // A number (a digit or `$`, then letters and digits) is copied
            // whole: its letters (0x10, 10UL, $FF) are not names (#279).
            if ((c >= (u8)'0' && c <= (u8)'9') || c == (u8)'$')
                {
                out.appendByte(c);
                i = i + (u32)1;
                while (i < len && Preprocessor.isIdentChar(expr.byteAt(i)))
                    {
                    out.appendByte(expr.byteAt(i));
                    i = i + (u32)1;
                    }
                }
            else if ((c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'a' && c <= (u8)'z') || c == (u8)'_')
                {
                while (i < len && Preprocessor.isIdentChar(expr.byteAt(i)))
                    i = i + (u32)1;
                out.appendByte((u8)'0');
                }
            else
                {
                out.appendByte(c);
                i = i + (u32)1;
                }
            }
        return out;
        }

    static bool isIdentChar(u8 c)
        {
        return (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'_';
        }

    // The expression grammar, one method per precedence level — the same shape
    // as the original's parseExprC…parsePrimary chain. `pos` is threaded by
    // reference through an ivar-free style: each level takes and returns it.
    void _skipSpaces(String* s, u32* pos)
        {
        u32 p = pos[0];
        while (p < s.byteLength() && (s.byteAt(p) == (u8)32 || s.byteAt(p) == (u8)9))
            p = p + (u32)1;
        pos[0] = p;
        }

    i64 _parseExpr(String* s, u32 startPos)
        {
        u32 p[1];
        p[0] = startPos;
        return _parseLogicalOr(s, &p[0]);
        }

    i64 _parseLogicalOr(String* s, u32* pos)
        {
        i64 a = _parseLogicalAnd(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] + (u32)1 < s.byteLength() && s.byteAt(pos[0]) == (u8)'|' && s.byteAt(pos[0] + (u32)1) == (u8)'|')
            {
            pos[0] = pos[0] + (u32)2;
            i64 b = _parseLogicalAnd(s, pos);
            a = ((a != (i64)0) || (b != (i64)0)) ? (i64)1 : (i64)0;
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseLogicalAnd(String* s, u32* pos)
        {
        i64 a = _parseBitOr(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] + (u32)1 < s.byteLength() && s.byteAt(pos[0]) == (u8)'&' && s.byteAt(pos[0] + (u32)1) == (u8)'&')
            {
            pos[0] = pos[0] + (u32)2;
            i64 b = _parseBitOr(s, pos);
            a = ((a != (i64)0) && (b != (i64)0)) ? (i64)1 : (i64)0;
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseBitOr(String* s, u32* pos)
        {
        i64 a = _parseBitXor(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] < s.byteLength() && s.byteAt(pos[0]) == (u8)'|' && !(pos[0] + (u32)1 < s.byteLength() && s.byteAt(pos[0] + (u32)1) == (u8)'|'))
            {
            pos[0] = pos[0] + (u32)1;
            i64 b = _parseBitXor(s, pos);
            a = a | b;
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseBitXor(String* s, u32* pos)
        {
        i64 a = _parseBitAnd(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] < s.byteLength() && s.byteAt(pos[0]) == (u8)'^')
            {
            pos[0] = pos[0] + (u32)1;
            i64 b = _parseBitAnd(s, pos);
            a = a ^ b;
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseBitAnd(String* s, u32* pos)
        {
        i64 a = _parseEquality(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] < s.byteLength() && s.byteAt(pos[0]) == (u8)'&' && !(pos[0] + (u32)1 < s.byteLength() && s.byteAt(pos[0] + (u32)1) == (u8)'&'))
            {
            pos[0] = pos[0] + (u32)1;
            i64 b = _parseEquality(s, pos);
            a = a & b;
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseEquality(String* s, u32* pos)
        {
        i64 a = _parseRelational(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] + (u32)1 < s.byteLength())
            {
            u8 c0 = s.byteAt(pos[0]);
            u8 c1 = s.byteAt(pos[0] + (u32)1);
            if (c0 == (u8)'=' && c1 == (u8)'=')
                {
                pos[0] = pos[0] + (u32)2;
                i64 b = _parseRelational(s, pos);
                a = (a == b) ? (i64)1 : (i64)0;
                }
            else if (c0 == (u8)'!' && c1 == (u8)'=')
                {
                pos[0] = pos[0] + (u32)2;
                i64 b = _parseRelational(s, pos);
                a = (a != b) ? (i64)1 : (i64)0;
                }
            else
                {
                break;
                }
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseRelational(String* s, u32* pos)
        {
        i64 a = _parseShift(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] < s.byteLength())
            {
            u8 c0 = s.byteAt(pos[0]);
            u8 c1 = (pos[0] + (u32)1 < s.byteLength()) ? s.byteAt(pos[0] + (u32)1) : (u8)0;
            if (c0 == (u8)'<' && c1 == (u8)'=')
                {
                pos[0] = pos[0] + (u32)2;
                i64 b = _parseShift(s, pos);
                a = (a <= b) ? (i64)1 : (i64)0;
                }
            else if (c0 == (u8)'>' && c1 == (u8)'=')
                {
                pos[0] = pos[0] + (u32)2;
                i64 b = _parseShift(s, pos);
                a = (a >= b) ? (i64)1 : (i64)0;
                }
            else if (c0 == (u8)'<' && c1 != (u8)'<')
                {
                pos[0] = pos[0] + (u32)1;
                i64 b = _parseShift(s, pos);
                a = (a < b) ? (i64)1 : (i64)0;
                }
            else if (c0 == (u8)'>' && c1 != (u8)'>')
                {
                pos[0] = pos[0] + (u32)1;
                i64 b = _parseShift(s, pos);
                a = (a > b) ? (i64)1 : (i64)0;
                }
            else
                {
                break;
                }
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseShift(String* s, u32* pos)
        {
        i64 a = _parseAdditive(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] + (u32)1 < s.byteLength())
            {
            u8 c0 = s.byteAt(pos[0]);
            u8 c1 = s.byteAt(pos[0] + (u32)1);
            if (c0 == (u8)'<' && c1 == (u8)'<')
                {
                pos[0] = pos[0] + (u32)2;
                i64 b = _parseAdditive(s, pos);
                a = a << b;
                }
            else if (c0 == (u8)'>' && c1 == (u8)'>')
                {
                pos[0] = pos[0] + (u32)2;
                i64 b = _parseAdditive(s, pos);
                a = a >> b;
                }
            else
                {
                break;
                }
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseAdditive(String* s, u32* pos)
        {
        i64 a = _parseMultiplicative(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] < s.byteLength())
            {
            u8 c = s.byteAt(pos[0]);
            if (c == (u8)'+')
                {
                pos[0] = pos[0] + (u32)1;
                a = a + _parseMultiplicative(s, pos);
                }
            else if (c == (u8)'-')
                {
                pos[0] = pos[0] + (u32)1;
                a = a - _parseMultiplicative(s, pos);
                }
            else
                {
                break;
                }
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseMultiplicative(String* s, u32* pos)
        {
        i64 a = _parseUnary(s, pos);
        _skipSpaces(s, pos);
        while (pos[0] < s.byteLength())
            {
            u8 c = s.byteAt(pos[0]);
            if (c == (u8)'*')
                {
                pos[0] = pos[0] + (u32)1;
                a = a * _parseUnary(s, pos);
                }
            else if (c == (u8)'/')
                {
                pos[0] = pos[0] + (u32)1;
                i64 b = _parseUnary(s, pos);
                a = (b == (i64)0) ? (i64)0 : (a / b); // no division by zero
                }
            else if (c == (u8)'%')
                {
                pos[0] = pos[0] + (u32)1;
                i64 b = _parseUnary(s, pos);
                a = (b == (i64)0) ? (i64)0 : (a % b);
                }
            else
                {
                break;
                }
            _skipSpaces(s, pos);
            }
        return a;
        }

    i64 _parseUnary(String* s, u32* pos)
        {
        _skipSpaces(s, pos);
        if (pos[0] < s.byteLength())
            {
            u8 c = s.byteAt(pos[0]);
            if (c == (u8)'!')
                {
                pos[0] = pos[0] + (u32)1;
                return (_parseUnary(s, pos) == (i64)0) ? (i64)1 : (i64)0;
                }
            if (c == (u8)'-')
                {
                pos[0] = pos[0] + (u32)1;
                return (i64)0 - _parseUnary(s, pos);
                }
            if (c == (u8)'+')
                {
                pos[0] = pos[0] + (u32)1;
                return _parseUnary(s, pos);
                }
            if (c == (u8)'~')
                {
                pos[0] = pos[0] + (u32)1;
                return ~_parseUnary(s, pos);
                }
            }
        return _parsePrimary(s, pos);
        }

    i64 _parsePrimary(String* s, u32* pos)
        {
        _skipSpaces(s, pos);
        if (pos[0] >= s.byteLength())
            {
            _error(String.withCString("unexpected end of #if expression"));
            return (i64)0;
            }
        u8 c = s.byteAt(pos[0]);

        if (c == (u8)'(')
            {
            pos[0] = pos[0] + (u32)1;
            i64 v = _parseLogicalOr(s, pos);
            _skipSpaces(s, pos);
            if (pos[0] < s.byteLength() && s.byteAt(pos[0]) == (u8)')')
                pos[0] = pos[0] + (u32)1;
            else
                _error(String.withCString("missing ')' in #if expression"));
            return v;
            }

        if (c >= (u8)'0' && c <= (u8)'9')
            {
            i64 v = (i64)0;
            i64 base = (i64)10;
            if (c == (u8)'0' && pos[0] + (u32)1 < s.byteLength())
                {
                u8 c1 = s.byteAt(pos[0] + (u32)1);
                if (c1 == (u8)'x' || c1 == (u8)'X')
                    {
                    base = (i64)16;
                    pos[0] = pos[0] + (u32)2;
                    }
                }
            while (pos[0] < s.byteLength())
                {
                u8 d = s.byteAt(pos[0]);
                i64 digit = (i64)-1;
                if (d >= (u8)'0' && d <= (u8)'9')
                    digit = (i64)(d - (u8)'0');
                else if (base == (i64)16 && d >= (u8)'A' && d <= (u8)'F')
                    digit = (i64)10 + (i64)(d - (u8)'A');
                else if (base == (i64)16 && d >= (u8)'a' && d <= (u8)'f')
                    digit = (i64)10 + (i64)(d - (u8)'a');
                if (digit < (i64)0)
                    break;
                v = v * base + digit;
                pos[0] = pos[0] + (u32)1;
                }
            // C's integer suffixes (10UL, 0x10u): the value is the same (#279).
            while (pos[0] < s.byteLength() && (s.byteAt(pos[0]) == (u8)'u' || s.byteAt(pos[0]) == (u8)'U'
                                               || s.byteAt(pos[0]) == (u8)'l' || s.byteAt(pos[0]) == (u8)'L'))
                pos[0] = pos[0] + (u32)1;
            return v;
            }

        // xtc-style hex literal
        if (c == (u8)'$')
            {
            pos[0] = pos[0] + (u32)1;
            i64 v = (i64)0;
            while (pos[0] < s.byteLength())
                {
                u8 d = s.byteAt(pos[0]);
                i64 digit = (i64)-1;
                if (d >= (u8)'0' && d <= (u8)'9')
                    digit = (i64)(d - (u8)'0');
                else if (d >= (u8)'A' && d <= (u8)'F')
                    digit = (i64)10 + (i64)(d - (u8)'A');
                else if (d >= (u8)'a' && d <= (u8)'f')
                    digit = (i64)10 + (i64)(d - (u8)'a');
                if (digit < (i64)0)
                    break;
                v = v * (i64)16 + digit;
                pos[0] = pos[0] + (u32)1;
                }
            return v;
            }

        _error(String.withCString("unexpected character in #if expression"));
        pos[0] = pos[0] + (u32)1;
        return (i64)0;
        }

    // ── Directives ───────────────────────────────────────────────
    void processDirective(String* line, String* filename, u32 lineNumber, String* output)
        {
        String* content = line.substringFromByte((u32)1).trimmed();

        if (Preprocessor._hasCPrefix(content, "import"))
            {
            handleInclude(content, filename, lineNumber, output, true);
            return;
            }
        if (Preprocessor._hasCPrefix(content, "include"))
            {
            handleInclude(content, filename, lineNumber, output, false);
            return;
            }
        if (Preprocessor._hasCPrefix(content, "use") && (content.byteLength() == (u32)3 || !Preprocessor.isIdentChar(content.byteAt((u32)3))))
            {
            // `#use K` == `#import <K>` plus a `use K;` line for the parser.
            String* rest = content.substringFromByte((u32)3).trimmed();
            bool wasAngle = rest.byteLength() >= (u32)2 && rest.byteAt((u32)0) == (u8)'<' && rest.byteAt(rest.byteLength() - (u32)1) == (u8)'>';
            bool wasQuote = rest.byteLength() >= (u32)2 && rest.byteAt((u32)0) == (u8)34 && rest.byteAt(rest.byteLength() - (u32)1) == (u8)34;
            if (wasAngle || wasQuote)
                rest = rest.substringBytes((u32)1, rest.byteLength() - (u32)2);
            if (rest.byteLength() > (u32)3 && (rest.hasSuffix(String.withCString(".xc")) || rest.hasSuffix(String.withCString(".xt"))))
                rest = rest.substringBytes((u32)0, rest.byteLength() - (u32)3);
            if (rest.byteLength() == (u32)0)
                {
                _error(String.withCString("#use requires a class name"));
                return;
                }
            String* synth = String.withCString("");
            if (wasAngle)
                synth.appendFormat("import <%s>", rest.cString());
            else
                synth.appendFormat("import \"%s\"", rest.cString());
            handleInclude(synth, filename, lineNumber, output, true);
            output.appendFormat("use %s;\n", rest.cString());
            return;
            }
        // `#package <ns>` — the host import namespace for subsequent bodyless
        // (imported) declarations, rewritten to a `package <ns>;` line the
        // parser consumes, exactly as `#use` becomes `use K;`.
        //
        // A HARD ERROR off wasm32: it performs no lookup, so there is nothing
        // to degrade silently, and it appears only in per-platform files.
        // Without it the externs land in `env`, and the loader — which
        // supplies them under `browser` — hands back a stub that throws when
        // called. That was a wasm program that built, ran, and trapped.
        if (Preprocessor._hasCPrefix(content, "package") && (content.byteLength() == (u32)7 || !Preprocessor.isIdentChar(content.byteAt((u32)7))))
            {
            if (_arch == 0 || !_arch.equals(String.withCString("wasm32")))
                {
                _error(String.withCString("#package names a host import namespace, "
                                          "which this target does not have (wasm32 only)"));
                return;
                }
            String* rest = content.substringFromByte((u32)7).trimmed();
            bool ang = rest.byteLength() >= (u32)2 && rest.byteAt((u32)0) == (u8)'<' && rest.byteAt(rest.byteLength() - (u32)1) == (u8)'>';
            bool qot = rest.byteLength() >= (u32)2 && rest.byteAt((u32)0) == (u8)34 && rest.byteAt(rest.byteLength() - (u32)1) == (u8)34;
            if (ang || qot)
                rest = rest.substringBytes((u32)1, rest.byteLength() - (u32)2);
            if (rest.byteLength() == (u32)0)
                {
                _error(String.withCString("#package requires a namespace name"));
                return;
                }
            _currentPackage = rest;
            output.appendFormat("package %s;\n", rest.cString());
            return;
            }
        if (Preprocessor._hasCPrefix(content, "define"))
            {
            _defineFile = filename;
            handleDefine(content);
            _defineFile = (String*)0;
            return;
            }
        if (Preprocessor._hasCPrefix(content, "undef"))
            {
            String* name = content.substringFromByte((u32)5).trimmed();
            _macros.remove((Hashable*)name);
            _macroFiles.remove((Hashable*)name);
            return;
            }
        // #warning and #error carry their location, as every other
        // diagnostic does, and an empty one names the directive.
        if (Preprocessor._hasCPrefix(content, "warning"))
            {
            String* msg = content.substringFromByte((u32)7).trimmed();
            if (msg.byteLength() == (u32)0)
                msg = String.withCString("#warning");
            _warn("", Preprocessor.positionedAs(filename, lineNumber, "warning", msg));
            return;
            }
        if (Preprocessor._hasCPrefix(content, "error"))
            {
            String* msg = content.substringFromByte((u32)5).trimmed();
            if (msg.byteLength() == (u32)0)
                msg = String.withCString("#error");
            _error(Preprocessor.positionedAs(filename, lineNumber, "error", msg));
            return;
            }
        // #goal speed|accuracy: the unit's default goal. As the reference.
        if (Preprocessor._hasCPrefix(content, "goal") && (content.byteLength() == (u32)4 || !Preprocessor.isIdentChar(content.byteAt((u32)4))))
            {
            String* g = content.substringFromByte((u32)4).trimmed();
            if (g.equals(String.withCString("speed")))
                _goal = (u32)1;
            else if (g.equals(String.withCString("accuracy")))
                _goal = (u32)2;
            else
                {
                String* m = String.withCString("'#goal' takes speed or accuracy, not '");
                m.append(g);
                m.appendCString("'");
                _error(Preprocessor.positionedAs(filename, lineNumber, "error", m));
                }
            return;
            }
        if (Preprocessor._hasCPrefix(content, "ifdef") && (content.byteLength() == (u32)5 || !Preprocessor.isIdentChar(content.byteAt((u32)5))))
            {
            String* rest = content.substringFromByte((u32)5).trimmed();
            pushIf(_macros.contains((Hashable*)rest));
            output.appendByte((u8)10);
            return;
            }
        if (Preprocessor._hasCPrefix(content, "ifndef") && (content.byteLength() == (u32)6 || !Preprocessor.isIdentChar(content.byteAt((u32)6))))
            {
            String* rest = content.substringFromByte((u32)6).trimmed();
            pushIf(!_macros.contains((Hashable*)rest));
            output.appendByte((u8)10);
            return;
            }
        if (Preprocessor._hasCPrefix(content, "if") && (content.byteLength() == (u32)2 || !Preprocessor.isIdentChar(content.byteAt((u32)2))))
            {
            String* expr = content.substringFromByte((u32)2).trimmed();
            i64 v = evaluateIfExpression(expr);
            pushIf(v != (i32)0);
            output.appendByte((u8)10);
            return;
            }
        if (Preprocessor._hasCPrefix(content, "elif") && (content.byteLength() == (u32)4 || !Preprocessor.isIdentChar(content.byteAt((u32)4))))
            {
            applyElif(content.substringFromByte((u32)4).trimmed());
            output.appendByte((u8)10);
            return;
            }
        if (Preprocessor._sameCString(content, "else") || Preprocessor._hasCPrefix(content, "else "))
            {
            applyElse();
            output.appendByte((u8)10);
            return;
            }
        if (Preprocessor._sameCString(content, "endif") || Preprocessor._hasCPrefix(content, "endif "))
            {
            if (_ifStack.count() == (u32)0)
                _error(String.withCString("#endif without matching #if"));
            else
                _ifStack.removeLast();
            output.appendByte((u8)10);
            return;
            }

        String* unknown = String.withCString("Unknown preprocessor directive: #");
        unknown.append(content);
        _warn("unknown-pragma", Preprocessor.positionedAs(filename, lineNumber, "warning", unknown));
        output.appendByte((u8)10);
        }

    // #import / #include. The quote form searches the current file's directory
    // first, the angle form does not — except that a file already living in a
    // search directory (a library) gets no head start either way, which is what
    // lets generic/lib/Object.xc pick up the TARGET's String rather than its own
    // neighbour.
    // An #import or #include, and then the standard-library files of any
    // library it named (bug 637): imported once each, as source, right there.
    void handleInclude(String* content, String* filename, u32 line, String* output, bool onceOnly)
        {
        handleIncludeOne(content, filename, line, output, onceOnly);
        // This include's own queue, taken whole: each file below may #import
        // further, and a nested include draining the shared queue took the
        // rest of these files inside the first one, so they came out in
        // reverse (a library client's classes in a different order from the
        // reference's). Each file is imported in turn, as the reference does
        // inside its own loop.
        Array* stds = _pendingStd;
        _pendingStd = new Array();
        Array* defs = _pendingDefines;
        _pendingDefines = new Array();
        // The runtime the library's state is bound to (#1649), with its own
        // standard library, ahead of the library's. As the reference.
        if (_pendingRuntime)
            {
            _pendingRuntime = false;
            if (!_runtimeTaken)
                {
                _runtimeTaken = true;
                String* imp = String.withCString("import <");
                imp.append(_runtimeName);
                imp.appendCString(">");
                handleInclude(imp, filename, line, output, true);
                }
            }
        for (u32 si = (u32)0; si < stds.count(); si = si + (u32)1)
            {
            String* nm = (String*)stds.get(si);
            String* imp = String.withCString("import <");
            imp.append(nm);
            imp.appendCString(">");
            // A standard-library file the library uses: found where the
            // standard library finds it (#1794), not where a program would.
            _stdReimport = true;
            handleInclude(imp, filename, line, output, true);
            _stdReimport = false;
            }
        for (u32 di = (u32)0; di < defs.count(); di = di + (u32)1)
            {
            String* d = (String*)defs.get(di);
            u32 e = (u32)0;
            while (e < d.byteLength() && Preprocessor.isIdentChar(d.byteAt(e)))
                e = e + (u32)1;
            if (_macros.get((Hashable*)d.substringBytes((u32)0, e)) != (Object*)0)
                continue;
            String* def = String.withCString("define ");
            def.append(d);
            _defineFile = String.withCString("<iface>");
            handleDefine(def);
            _defineFile = (String*)0;
            }
        }

    void handleIncludeOne(String* content, String* filename, u32 line, String* output, bool onceOnly)
        {
        String* rest = content;
        if (Preprocessor._hasCPrefix(rest, "import"))
            rest = rest.substringFromByte((u32)6);
        else if (Preprocessor._hasCPrefix(rest, "include"))
            rest = rest.substringFromByte((u32)7);
        rest = rest.trimmed();

        String* target = (String*)0;
        bool isSystemForm = false;
        if (rest.byteLength() >= (u32)2 && rest.byteAt((u32)0) == (u8)'<' && rest.byteAt(rest.byteLength() - (u32)1) == (u8)'>')
            {
            target = rest.substringBytes((u32)1, rest.byteLength() - (u32)2);
            isSystemForm = true;
            }
        else if (rest.byteLength() >= (u32)2 && rest.byteAt((u32)0) == (u8)34 && rest.byteAt(rest.byteLength() - (u32)1) == (u8)34)
            {
            target = rest.substringBytes((u32)1, rest.byteLength() - (u32)2);
            }
        else
            {
            _error(Preprocessor.positioned(filename, line, String.withCString("Malformed #include/#import directive")));
            return;
            }

        // Sandboxed: the resolver's text, or an error; no search, no file.
        if (_sandboxed)
            {
            callback rs String*(String* name, String* from) = _resolver;
            if (!rs)
                {
                _error(Preprocessor.positioned(filename, line,
                       String.withFormat("#import of '%s' needs an import resolver here", target.cString())));
                return;
                }
            String* key = String.withCString("<import>/");
            key.append(target);
            if (onceOnly && _imported.contains((Hashable*)key))
                return;
            String* text = rs(target, filename);
            if (text == (String*)0)
                {
                _error(Preprocessor.positioned(filename, line,
                       String.withFormat("Cannot find include file '%s'", target.cString())));
                return;
                }
            if (onceOnly)
                _imported.add((Hashable*)key);
            output.append(preprocessSource(text, target));
            return;
            }

        Array* searchPaths = new Array();
        if (!isSystemForm)
            {
            String* currentDir = filename.deletingLastPathComponent();
            bool currentIsLibraryDir = false;
            String* curCanon = Preprocessor.canonPath(currentDir);
            for (u32 i = (u32)0; i < _includePaths.count(); i = i + (u32)1)
                {
                String* dir = (String*)_includePaths.get(i);
                if (Preprocessor.canonPath(dir).equals(curCanon))
                    currentIsLibraryDir = true;
                }
            if (!currentIsLibraryDir)
                searchPaths.add((Object*)currentDir);
            // A standard-library file's quoted import (#1155): the include
            // directories inside the toolchain's library tree (the directory
            // above support/<plat>/lib and support/generic/lib) first, in the
            // include order, then the rest. A user's directory on -I, outside
            // that tree, never puts its file of the same name in place of
            // the library's; inside the tree the order is the include
            // order, as it was (the platform's copy before generic's, and
            // every library file finding the copy the program's own files
            // find).
            String* curAbs = Preprocessor.canonPath(Preprocessor.absPath(currentDir));
            bool inStdlib = false;
            for (u32 i = (u32)0; i < _stdlibDirs.count() && !inStdlib; i = i + (u32)1)
                inStdlib = ((String*)_stdlibDirs.get(i)).equals(curAbs);
            // The Crypto framework's files the standard library compiles in
            // (#1794) come first for a standard-library file, and for no one
            // else.
            if (inStdlib)
                searchPaths.addAll(_stdlibOnly);
            if (inStdlib)
                for (u32 i = (u32)0; i < _includePaths.count(); i = i + (u32)1)
                    {
                    String* dir = (String*)_includePaths.get(i);
                    String* da = Preprocessor.canonPath(Preprocessor.absPath(dir));
                    for (u32 k = (u32)0; k < _stdlibDirs.count(); k = k + (u32)1)
                        {
                        String* root = ((String*)_stdlibDirs.get(k)).deletingLastPathComponent().deletingLastPathComponent();
                        if (da.equals(root) || da.hasPrefix(root.appending(String.withCString("/"))))
                            {
                            searchPaths.add((Object*)dir);
                            break;
                            }
                        }
                    }
            }
        // A library's stdImports entry is a standard-library import, and
        // finds the Crypto framework's files where the standard library
        // does (#1794). Read once, for this include only.
        bool stdRe = _stdReimport;
        _stdReimport = false;
        if (stdRe)
            searchPaths.addAll(_stdlibOnly);
        searchPaths.addAll(_includePaths);

        // A bare module name also tries `<name>.xc`, so `#import <X>` resolves a
        // source class as well as a binary library. `.xt` is the OLD extension
        // and is still honoured two ways — a bare name falls back to it, and an
        // explicit `#import "Stdio.xt"` that is missing retries as `Stdio.xc`,
        // which is what lets a tree that has NOT been renamed keep importing
        // libraries that have. Must match the ObjC resolver exactly: a bare
        // import that finds a different file in the two implementations is a
        // divergence no differential would attribute to the preprocessor.
        bool bareName = (target.indexOfByte((u8)'.') == String.notFound());
        String* renamed = (String*)0;
        if (target.hasSuffix(String.withCString(".xt")))
            {
            renamed = target.substringBytes((u32)0, target.byteLength() - (u32)3);
            renamed.append(String.withCString(".xc"));
            }
        String* foundPath = (String*)0;
        // An ABSOLUTE path names its file: no search list, as C includes have
        // always read. Checked with the same case-exact test.
        bool absolute = target.hasPrefix(String.withCString("/")) || target.hasPrefix(String.withCString("\\"))
                     || (target.byteLength() > (u32)2 && target.byteAt((u32)1) == (u8)':');
        if (absolute)
            {
            if (Files.existsExact(target))
                foundPath = target;
            else if (renamed != (String*)0 && Files.existsExact(renamed))
                foundPath = renamed;
            }
        // A file that imports its own name means something else by it:
        // `#use <UXKit>` in a UXKit.xc that stands in for the library
        // (#1241). Importing itself is a no-op, so such a candidate is passed
        // over (usableCand) and the search goes on, to a later directory or
        // the library, instead of stopping at it and leaving the library
        // unread.
        for (u32 i = (u32)0; i < searchPaths.count() && foundPath == 0 && !absolute; i = i + (u32)1)
            {
            String* dir = (String*)searchPaths.get(i);
            String* candidate = dir.appendingPathComponent(target);
            if (Preprocessor.usableCand(candidate, filename))
                {
                foundPath = candidate;
                }
            else if (renamed != (String*)0)
                {
                String* rc = dir.appendingPathComponent(renamed);
                if (Preprocessor.usableCand(rc, filename))
                    foundPath = rc;
                }
            if (foundPath == (String*)0 && bareName)
                {
                String* withExt = candidate.appendingPathExtension(String.withCString("xc"));
                if (Preprocessor.usableCand(withExt, filename))
                    foundPath = withExt;
                else
                    {
                    withExt = candidate.appendingPathExtension(String.withCString("xt"));
                    if (Preprocessor.usableCand(withExt, filename))
                        foundPath = withExt;
                    }
                }
            }

        // Not a source file — a shared library is RECORDED, not included; the
        // caller (xtfe) turns the recorded path into typed declarations. A
        // BARE `<name>.xtc.iface`, as `xcc -c` leaves beside its object, is the
        // module's header and resolves the same way — listed LAST per dir so a
        // real library still wins when both exist, mirroring the reference's
        // candidate order (separate-compilation stage 3). Binary libraries are
        // recorded but the port has no Mach-O/ELF section readers, so the
        // caller refuses them loudly rather than compiling without imports.
        if (foundPath == 0 && (_libraryPaths.count() > (u32)0 || _thirdPartyRoots.count() > (u32)0))
            {
            // The extension order is TARGET-DRIVEN, as the reference does it
            // (XTCompilerDriver's `sharedLibExtensions`): pin the right object
            // format first so a stale sibling of the wrong one in a -L dir can
            // never be picked. This used to be a fixed chain — dylib, so, wasm
            // — for every target, which had two consequences. A wasm build
            // could match a stray `.so`; and win64, whose system libraries are
            // mingw IMPORT LIBRARIES (`libuser32.a`), matched nothing at all,
            // so a program naming any Win32 library beyond the three bundled
            // stubs could not be compiled (bug 120).
            _skippedLibs = (Array*)0;
            Array* exts = new Array();
            // The target row's order when the driver gave one (the reference's
            // sharedLibExtensions); else decided by the arch, as before.
            if (_libExts != (Array*)0)
                {
                for (u32 xe = (u32)0; xe < _libExts.count(); xe = xe + (u32)1)
                    exts.add(_libExts.get(xe));
                }
            else
            if (_arch != 0 && _arch.equals(String.withCString("win64")))
                {
                // The xtc DLL first — it carries the `.xtc_iface` section the
                // front end reads — then its import lib, then a SYSTEM import
                // library, which is what `libcomdlg32.a` is.
                exts.add((Object*)String.withCString("dll"));
                exts.add((Object*)String.withCString("dll.a"));
                exts.add((Object*)String.withCString("a"));
                }
            else if (_arch != 0 && _arch.equals(String.withCString("wasm32")))
                {
                // A wasm LIBRARY carries its interface in an `xtc.iface`
                // custom section, so the module IS the header.
                exts.add((Object*)String.withCString("wasm"));
                }
            else if (_arch != 0 && _arch.equals(String.withCString("arm64")))
                {
                exts.add((Object*)String.withCString("dylib"));
                exts.add((Object*)String.withCString("so"));
                }
            else
                {
                exts.add((Object*)String.withCString("so"));
                exts.add((Object*)String.withCString("dylib"));
                }
            for (u32 i = (u32)0; i < _libraryPaths.count(); i = i + (u32)1)
                {
                String* dir = (String*)_libraryPaths.get(i);
                for (u32 e = (u32)0; e < exts.count(); e = e + (u32)1)
                    {
                    String* cand = String.withCString("lib");
                    cand.append(target);
                    cand.appendCString(".");
                    cand.append((String*)exts.get(e));
                    String* p = dir.appendingPathComponent(cand);
                    if (Files.existsExact(p) && libUsable(p))
                        {
                        takeLib(p, filename, line);
                        return;
                        }
                    }
                // Already a lib name? The reference tries the bare stem too,
                // so `#use <libfoo.a>` and the like resolve.
                String* pbare = dir.appendingPathComponent(target);
                if (Files.existsExact(pbare) && libUsable(pbare))
                    {
                    takeLib(pbare, filename, line);
                    return;
                    }
                String* cand3 = String.withString(target);
                cand3.appendCString(".xtc.iface");
                String* p3 = dir.appendingPathComponent(cand3);
                if (Files.existsExact(p3) && libUsable(p3))
                    {
                    takeLib(p3, filename, line);
                    return;
                    }
                }
            if (_arch != 0 && probeThirdParty(target, isSystemForm, exts, filename, line))
                return;
            // Every copy found unreadable: take the first, and the import
            // refuses it by path as before.
            if (_skippedLibs != (Array*)0 && _skippedLibs.count() > (u32)0)
                {
                String* first = (String*)((Array*)_skippedLibs.get((u32)0)).get((u32)0);
                _skippedLibs = (Array*)0;
                noteMetadataImport(first);
                return;
                }
            }
        if (foundPath == 0 && _appleFrameworks && probeAppleFramework(target))
            return;

        if (foundPath == 0)
            {
            // Name the file that asked and the places looked: an include that
            // is not found is nearly always a search-path problem, and the
            // paths are the answer.
            // `file:line:1: error: …` — the directive's own line, column 1,
            // which is where the reference points too (bug 129's last two
            // diag-diff cases; an include the compiler cannot find is the one
            // diagnostic a user hits first, and it had no line to jump to).
            String* msg = String.withString(filename);
            if (line != (u32)0)
                {
                msg.appendByte((u8)':');
                msg.append(String.withU32(line));
                msg.appendCString(":1");
                }
            msg.appendCString(": error: Cannot find include file '");
            msg.append(target);
            // The directories comma-separated, as the reference lists them.
            msg.appendCString("' (searched: ");
            for (u32 i = (u32)0; i < _includePaths.count(); i = i + (u32)1)
                {
                if (i > (u32)0)
                    msg.appendCString(", ");
                msg.appendCString("'");
                msg.append((String*)_includePaths.get(i));
                msg.appendCString("'");
                }
            for (u32 i = (u32)0; i < _libraryPaths.count(); i = i + (u32)1)
                {
                msg.appendCString(", -L '");
                msg.append((String*)_libraryPaths.get(i));
                msg.appendCString("'");
                }
            msg.appendCString(")");
            _error(msg);
            return;
            }

        if (onceOnly)
            {
            String* key = Preprocessor.canonPath(Preprocessor.absPath(foundPath));
            // The already-imported check comes FIRST, and the prelude record
            // after it — the order the reference uses (XTPreprocessor.m, the
            // `_importedFiles` early return above `_mutablePreludeFiles`).
            //
            // Recording before it looks equivalent and is not: the file being
            // COMPILED is registered as imported before the prelude runs, so
            // when the prelude also imports it — which it does for every
            // `support/*/lib/*.xc` — the unit marked ITSELF ambient and its
            // whole public surface vanished from the interface. `Array.xc`
            // published no Array class, no functions and no typedefs.
            //
            // The intent the old order was reaching for still holds without
            // it: the prelude imports Stdio FIRST, so Stdio is recorded on
            // that first sighting, and a later explicit `#import "Stdio.xc"`
            // (a once-only no-op) still does not make Stdio this module's to
            // export.
            if (_imported.contains((Hashable*)key))
                return;
            _imported.add((Hashable*)key);
            // A prelude file a library provides (#1762: one whose declarations
            // differ from the library's copy, which the client takes from the
            // library's interface): skipped, as a provided import is.
            String* ppn = _inPrelude ? stdNameOf(key) : (String*)0;
            if (ppn != (String*)0 && _provided.contains((Hashable*)ppn))
                {
                noteRequested(ppn);
                return;
                }
            if (_inPrelude)
                {
                // A prelude file the target's runtime library provides (the
                // standard library from libRuntimeSupport, --foundation-lib,
                // #566): the library instead, as below. libRuntime provides
                // none of the prelude's files.
                String* ppn = stdNameOf(key);
                if (ppn != (String*)0 && !_runtimeTaken && _runtimeOffer.contains((Hashable*)ppn))
                    {
                    _runtimeTaken = true;
                    String* imp = String.withCString("import <");
                    imp.append(_runtimeName);
                    imp.appendCString(">");
                    handleInclude(imp, filename, line, output, true);
                    }
                if (ppn != (String*)0 && _provided.contains((Hashable*)ppn))
                    {
                    noteRequested(ppn);
                    return;
                    }
                _preludeFiles.add((Hashable*)key);
                // …and under the spelling that reaches `#line`, which is
                // what an AST node carries. The consumer (IfaceWrite) then
                // needs no path canonicaliser of its own — a second copy of
                // that rule is a second thing to drift.
                _preludeFiles.add((Hashable*)String.withString(foundPath));
                String* pn = stdNameOf(key);
                if (pn != (String*)0)
                    {
                    _preludeNames.add((Object*)pn);
                    noteSpellings(pn, key, foundPath);
                    }
                }
            else
                {
                // A standard-library file imported outside the prelude
                // (bug 637), under both spellings, as the prelude's are.
                for (u32 i = (u32)0; i < _stdlibDirs.count(); i = i + (u32)1)
                    {
                    String* pre = String.withString((String*)_stdlibDirs.get(i));
                    pre.appendCString("/");
                    if (key.hasPrefix(pre))
                        {
                        String* nm = key.substringFromByte(pre.byteLength());
                        // The first file the target's libRuntime provides:
                        // the library instead, once.
                        if (!_runtimeTaken && _runtimeOffer.contains((Hashable*)nm))
                            {
                            _runtimeTaken = true;
                            String* imp = String.withCString("import <");
                            imp.append(_runtimeName);
                            imp.appendCString(">");
                            handleInclude(imp, filename, line, output, true);
                            }
                        // Provided by an imported library (libRuntime, or an
                        // xc library, #1695): its declarations came with that
                        // library's interface.
                        if (_provided.contains((Hashable*)nm) && !_sourceAlso.contains((Hashable*)nm))
                            {
                            noteRequested(nm);
                            return;
                            }
                        // Building libRuntime: one of its own files.
                        // An xc library: one no library it imports carries
                        // (#1695).
                        if (_runtimeMembers.contains((Hashable*)nm)
                            || (_runtimeAllStd && !Preprocessor.keepAsSource(nm) && !_carried.contains((Hashable*)nm)))
                            {
                            _runtimeMembers.add((Hashable*)nm); // so providedFiles lists it
                            _runtimeFiles.add((Hashable*)key);
                            _runtimeFiles.add((Hashable*)String.withString(foundPath));
                            _runtimeNames.set((Hashable*)key, (Object*)nm);
                            _runtimeNames.set((Hashable*)String.withString(foundPath), (Object*)nm);
                            break;
                            }
                        _stdlibFiles.add((Hashable*)key);
                        _stdlibFiles.add((Hashable*)String.withString(foundPath));
                        noteSpellings(nm, key, foundPath);
                        bool seen = false;
                        for (u32 j = (u32)0; j < _stdNames.count() && !seen; j = j + (u32)1)
                            seen = ((String*)_stdNames.get(j)).equals(nm);
                        if (!seen)
                            _stdNames.add((Object*)nm);
                        break;
                        }
                    }
                }
            }

        String* included = Files.readText(foundPath);
        if (included == 0)
            {
            _error(String.withCString("Cannot read include file"));
            return;
            }
        // A `#package` inside an included header is scoped to that header: a
        // header imported mid-file must not leak its namespace into everything
        // after it (wasm-target.md §6 rule 2). Save it across the include and
        // emit a restore line — the parser tracks the package from the token
        // stream, so re-arming it needs a line, not just internal state.
        // `__none` clears it.
        //
        // Without this, support/wasm32/lib/Platform.xc's `#package browser`
        // stayed in force for every file included after it, and Math's
        // externs — `_xm_cosf`, `_xm_pow` — were imported from `browser`
        // instead of `env`. The loader supplies them under `env`, so the
        // module failed to instantiate: LinkError, not a wrong answer.
        String* savedPackage = _currentPackage;
        output.append(preprocessSource(included, foundPath));
        bool changed = (savedPackage == (String*)0) != (_currentPackage == (String*)0);
        if (!changed && savedPackage != (String*)0 && _currentPackage != (String*)0)
            changed = !savedPackage.equals(_currentPackage);
        if (changed)
            {
            output.appendFormat("package %s;\n",
                                savedPackage == (String*)0 ? "__none" : savedPackage.cString());
            _currentPackage = savedPackage;
            }
        }

    void handleDefine(String* content)
        {
        String* rest = content.substringFromByte((u32)6).trimmed();
        if (rest.byteLength() == (u32)0)
            {
            _error(String.withCString("#define requires a name"));
            return;
            }

        u32 idx = (u32)0;
        while (idx < rest.byteLength() && Preprocessor.isIdentChar(rest.byteAt(idx)))
            idx = idx + (u32)1;
        String* name = rest.substringBytes((u32)0, idx);
        String* remainder = rest.substringFromByte(idx);

        Array* params = (Array*)0;
        String* body = String.withCString("");

        if (remainder.byteLength() > (u32)0 && remainder.byteAt((u32)0) == (u8)'(')
            {
            u32 closeIdx = remainder.indexOfByte((u8)')');
            if (closeIdx == String.notFound())
                {
                _error(String.withCString("Unterminated macro parameter list"));
                return;
                }
            String* paramStr = remainder.substringBytes((u32)1, closeIdx - (u32)1);
            params = new Array();
            if (paramStr.byteLength() > (u32)0)
                {
                Array* raw = paramStr.splitOnByte((u8)',');
                for (u32 i = (u32)0; i < raw.count(); i = i + (u32)1)
                    {
                    String* p = (String*)raw.get(i);
                    params.add((Object*)p.trimmed());
                    }
                }
            body = remainder.substringFromByte(closeIdx + (u32)1).trimmed();
            }
        else
            {
            body = remainder.trimmed();
            }

        // A trailing `// comment` in a macro body is not part of the body.
        u32 slashes = body.byteIndexOf(String.withCString("//"));
        if (slashes != String.notFound())
            body = body.substringBytes((u32)0, slashes).trimmed();

        _macros.set((Hashable*)name, (Object*)MacroDef.with(name, params, body));
        if (_defineFile != (String*)0 && _defineFile.byteLength() > (u32)0)
            _macroFiles.set((Hashable*)name, (Object*)_defineFile);
        else
            _macroFiles.remove((Hashable*)name);
        }

    // ── Macro expansion ──────────────────────────────────────────
    // Blue-painting: a macro currently being expanded is not re-expanded, which
    // is what terminates `#define A A`.
    String* expandMacrosInText(String* text)
        {
        String* result = String.withCString("");
        u32 pos = (u32)0;
        u32 len = text.byteLength();

        while (pos < len)
            {
            u8 ch = text.byteAt(pos);

            // String and character literals pass through untouched.
            if (ch == (u8)34 || ch == (u8)39)
                {
                u8 quote = ch;
                result.appendByte(ch);
                pos = pos + (u32)1;
                while (pos < len)
                    {
                    u8 c = text.byteAt(pos);
                    if (c == (u8)92 && pos + (u32)1 < len)
                        {
                        result.appendByte(c);
                        result.appendByte(text.byteAt(pos + (u32)1));
                        pos = pos + (u32)2;
                        continue;
                        }
                    result.appendByte(c);
                    pos = pos + (u32)1;
                    if (c == quote)
                        break;
                    }
                continue;
                }

            if ((ch >= (u8)'A' && ch <= (u8)'Z') || (ch >= (u8)'a' && ch <= (u8)'z') || ch == (u8)'_')
                {
                u32 identStart = pos;
                while (pos < len && Preprocessor.isIdentChar(text.byteAt(pos)))
                    pos = pos + (u32)1;
                String* ident = text.substringBytes(identStart, pos - identStart);

                MacroDef* macro = (MacroDef* ?)_macros.get((Hashable*)ident);
                if (macro == 0 || _expanding.contains((Hashable*)ident))
                    {
                    result.append(ident);
                    continue;
                    }

                if (macro.functionLike())
                    {
                    u32 savedPos = pos;
                    while (pos < len && (text.byteAt(pos) == (u8)32 || text.byteAt(pos) == (u8)9))
                        pos = pos + (u32)1;
                    if (pos < len && text.byteAt(pos) == (u8)'(')
                        {
                        pos = pos + (u32)1;
                        u32 p[1];
                        p[0] = pos;
                        Array* args = parseCallArgs(text, &p[0]);
                        pos = p[0];
                        result.append(expandFunctionMacro(macro, args));
                        }
                    else
                        {
                        // No argument list: a function-like macro name alone is
                        // just an identifier.
                        pos = savedPos;
                        result.append(ident);
                        }
                    }
                else
                    {
                    _expanding.add((Hashable*)ident);
                    String* pasted = substituteInBody(macro.body(), (Map*)0, (Map*)0);
                    result.append(expandMacrosInText(pasted));
                    _expanding.remove((Hashable*)ident);
                    }
                continue;
                }

            result.appendByte(ch);
            pos = pos + (u32)1;
            }
        return result;
        }

    // Comma-separated arguments up to the matching ')', with nesting, and with
    // literals passing through whole so a comma inside one is not structure.
    Array* parseCallArgs(String* text, u32* posPtr)
        {
        Array* args = new Array();
        String* current = String.withCString("");
        i32 depth = (i32)1;
        u32 pos = posPtr[0];
        u32 len = text.byteLength();

        while (pos < len && depth > (i32)0)
            {
            u8 ch = text.byteAt(pos);

            if (ch == (u8)34 || ch == (u8)39)
                {
                u8 quote = ch;
                current.appendByte(ch);
                pos = pos + (u32)1;
                while (pos < len)
                    {
                    u8 c = text.byteAt(pos);
                    if (c == (u8)92 && pos + (u32)1 < len)
                        {
                        current.appendByte(c);
                        current.appendByte(text.byteAt(pos + (u32)1));
                        pos = pos + (u32)2;
                        continue;
                        }
                    current.appendByte(c);
                    pos = pos + (u32)1;
                    if (c == quote)
                        break;
                    }
                continue;
                }

            if (ch == (u8)'(')
                {
                depth = depth + (i32)1;
                current.appendByte(ch);
                pos = pos + (u32)1;
                }
            else if (ch == (u8)')')
                {
                depth = depth - (i32)1;
                if (depth == (i32)0)
                    {
                    pos = pos + (u32)1;
                    break;
                    }
                current.appendByte(ch);
                pos = pos + (u32)1;
                }
            else if (ch == (u8)',' && depth == (i32)1)
                {
                args.add((Object*)current.trimmed());
                current = String.withCString("");
                pos = pos + (u32)1;
                }
            else
                {
                current.appendByte(ch);
                pos = pos + (u32)1;
                }
            }

        String* last = current.trimmed();
        if (last.byteLength() > (u32)0 || args.count() > (u32)0)
            args.add((Object*)last);
        posPtr[0] = pos;
        return args;
        }

    // Each parameter carries TWO values: the raw spelling, which `#` and `##`
    // operate on, and the expanded one, which an ordinary substitution uses.
    // That split is what makes the two-level CAT(a,b) → CAT2(a,b) → a##b idiom
    // paste already-expanded arguments.
    String* expandFunctionMacro(MacroDef* macro, Array* args)
        {
        Map* rawArgs = new Map();
        Map* expandedArgs = new Map();

        Array* params = macro.params();
        u32 fixed = params.count();
        if (macro.varArgs())
            fixed = fixed - (u32)1;

        for (u32 i = (u32)0; i < fixed; i = i + (u32)1)
            {
            String* p = (String*)params.get(i);
            String* raw = (i < args.count()) ? (String*)args.get(i) : String.withCString("");
            rawArgs.set((Hashable*)p, (Object*)raw);
            expandedArgs.set((Hashable*)p, (Object*)expandMacrosInText(raw));
            }
        if (macro.varArgs())
            {
            String* vaRaw = String.withCString("");
            for (u32 i = fixed; i < args.count(); i = i + (u32)1)
                {
                if (i > fixed)
                    vaRaw.appendCString(", ");
                vaRaw.append((String*)args.get(i));
                }
            String* va = String.withCString("__VA_ARGS__");
            rawArgs.set((Hashable*)va, (Object*)vaRaw);
            expandedArgs.set((Hashable*)va, (Object*)expandMacrosInText(vaRaw));
            }

        _expanding.add((Hashable*)macro.name());
        String* substituted = substituteInBody(macro.body(), rawArgs, expandedArgs);
        String* expanded = expandMacrosInText(substituted);
        _expanding.remove((Hashable*)macro.name());
        return expanded;
        }

    // Split a macro body into preprocessing tokens. Substitution MUST be
    // token-aware: a plain textual replace rewrites the parameter's letters
    // wherever they occur, so a body mentioning `abs_val` with a parameter named
    // `a` came out as `<arg>bs_val`.
    Array* tokenizeMacroBody(String* body)
        {
        Array* toks = new Array();
        u32 pos = (u32)0;
        u32 len = body.byteLength();

        while (pos < len)
            {
            u8 ch = body.byteAt(pos);

            if (ch == (u8)32 || ch == (u8)9)
                {
                u32 start = pos;
                while (pos < len && (body.byteAt(pos) == (u8)32 || body.byteAt(pos) == (u8)9))
                    pos = pos + (u32)1;
                toks.add((Object*)body.substringBytes(start, pos - start));
                continue;
                }

            if (ch == (u8)34 || ch == (u8)39)
                {
                u8 quote = ch;
                u32 start = pos;
                pos = pos + (u32)1;
                while (pos < len)
                    {
                    u8 c = body.byteAt(pos);
                    if (c == (u8)92 && pos + (u32)1 < len)
                        {
                        pos = pos + (u32)2;
                        continue;
                        }
                    pos = pos + (u32)1;
                    if (c == quote)
                        break;
                    }
                toks.add((Object*)body.substringBytes(start, pos - start));
                continue;
                }

            if ((ch >= (u8)'A' && ch <= (u8)'Z') || (ch >= (u8)'a' && ch <= (u8)'z') || ch == (u8)'_')
                {
                u32 start = pos;
                while (pos < len && Preprocessor.isIdentChar(body.byteAt(pos)))
                    pos = pos + (u32)1;
                toks.add((Object*)body.substringBytes(start, pos - start));
                continue;
                }

            if (ch == (u8)'#')
                {
                if (pos + (u32)1 < len && body.byteAt(pos + (u32)1) == (u8)'#')
                    {
                    toks.add((Object*)String.withCString("##"));
                    pos = pos + (u32)2;
                    }
                else
                    {
                    toks.add((Object*)String.withCString("#"));
                    pos = pos + (u32)1;
                    }
                continue;
                }

            toks.add((Object*)body.substringBytes(pos, (u32)1));
            pos = pos + (u32)1;
            }
        return toks;
        }

    static bool _isSpaceToken(String* tok)
        {
        if (tok.byteLength() == (u32)0)
            return false;
        u8 c = tok.byteAt((u32)0);
        return c == (u8)32 || c == (u8)9;
        }

    String* stringizeArgument(String* arg)
        {
        String* out = String.withCString("\"");
        for (u32 i = (u32)0; i < arg.byteLength(); i = i + (u32)1)
            {
            u8 c = arg.byteAt(i);
            if (c == (u8)34 || c == (u8)92)
                out.appendByte((u8)92);
            out.appendByte(c);
            }
        out.appendByte((u8)34);
        return out;
        }

    // Index of the next non-whitespace token at or after `from`.
    u32 _nextReal(Array* toks, u32 from)
        {
        u32 j = from;
        while (j < toks.count() && Preprocessor._isSpaceToken((String*)toks.get(j)))
            j = j + (u32)1;
        return j;
        }

    String* substituteInBody(String* body, Map* rawArgs, Map* expandedArgs)
        {
        Array* toks = tokenizeMacroBody(body);
        Array* out = new Array();
        u32 i = (u32)0;
        u32 n = toks.count();
        bool pendingPaste = false;
        u32 argCount = (rawArgs == 0) ? (u32)0 : rawArgs.count();

        while (i < n)
            {
            String* tok = (String*)toks.get(i);

            if (Preprocessor._isSpaceToken(tok))
                {
                // Whitespace beside `##` is not part of the pasted spelling.
                u32 j = _nextReal(toks, i);
                bool nextIsPaste = (j < n) && Preprocessor._sameCString((String*)toks.get(j), "##");
                if (pendingPaste || nextIsPaste)
                    {
                    i = i + (u32)1;
                    continue;
                    }
                out.add((Object*)tok);
                i = i + (u32)1;
                continue;
                }

            if (Preprocessor._sameCString(tok, "##"))
                {
                pendingPaste = true;
                i = _nextReal(toks, i + (u32)1);
                continue;
                }

            String* piece = (String*)0;
            bool rhsIsVaArgs = false;

            if (Preprocessor._sameCString(tok, "#") && argCount > (u32)0)
                {
                u32 j = _nextReal(toks, i + (u32)1);
                if (j < n)
                    {
                    String* operand = (String*)toks.get(j);
                    String* raw = (String* ?)rawArgs.get((Hashable*)operand);
                    if (raw != 0)
                        {
                        piece = stringizeArgument(raw);
                        i = j + (u32)1;
                        }
                    }
                }

            if (piece == 0)
                {
                String* raw = (rawArgs == 0) ? (String*)0 : (String* ?)rawArgs.get((Hashable*)tok);
                if (raw != 0)
                    {
                    u32 j = _nextReal(toks, i + (u32)1);
                    bool nextIsPaste = (j < n) && Preprocessor._sameCString((String*)toks.get(j), "##");
                    if (pendingPaste || nextIsPaste)
                        piece = raw;
                    else
                        piece = (String*)expandedArgs.get((Hashable*)tok);
                    rhsIsVaArgs = Preprocessor._sameCString(tok, "__VA_ARGS__");
                    }
                else
                    {
                    piece = tok;
                    }
                i = i + (u32)1;
                }

            if (pendingPaste)
                {
                while (out.count() > (u32)0 && Preprocessor._isSpaceToken((String*)out.last()))
                    out.removeLast();

                bool droppedComma = false;
                if (piece.byteLength() == (u32)0 && rhsIsVaArgs && out.count() > (u32)0)
                    {
                    // GNU `, ## __VA_ARGS__` with no variadic tail: the comma goes.
                    String* lastTok = (String*)out.last();
                    if (Preprocessor._sameCString(lastTok, ","))
                        {
                        out.removeLast();
                        droppedComma = true;
                        }
                    }
                if (!droppedComma)
                    {
                    if (out.count() > (u32)0)
                        {
                        String* merged = String.withString((String*)out.last());
                        merged.append(piece);
                        out.removeLast();
                        out.add((Object*)merged);
                        }
                    else if (piece.byteLength() > (u32)0)
                        {
                        out.add((Object*)piece);
                        }
                    }
                pendingPaste = false;
                }
            else
                {
                out.add((Object*)piece);
                }
            }

        String* joined = String.withCString("");
        for (u32 k = (u32)0; k < out.count(); k = k + (u32)1)
            joined.append((String*)out.get(k));
        return joined;
        }

    // ── Small string helpers ─────────────────────────────────────
    // Comparisons against literals that allocate nothing — these run on every
    // token of every macro body.
    static bool _sameCString(String* s, string lit)
        {
        u8* a = s.cString();
        u8* b = (u8*)lit;
        u32 i = (u32)0;
        while (b[i] != (u8)0)
            {
            if (i >= s.byteLength())
                return false;
            if (a[i] != b[i])
                return false;
            i = i + (u32)1;
            }
        return i == s.byteLength();
        }

    static bool _hasCPrefix(String* s, string lit)
        {
        u8* a = s.cString();
        u8* b = (u8*)lit;
        u32 i = (u32)0;
        while (b[i] != (u8)0)
            {
            if (i >= s.byteLength())
                return false;
            if (a[i] != b[i])
                return false;
            i = i + (u32)1;
            }
        return true;
        }
    }
