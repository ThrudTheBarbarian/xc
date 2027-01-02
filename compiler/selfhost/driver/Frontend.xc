// Frontend.xc — preprocess, lex, parse, analyse, lower. SHARED.
// =================================================================
//
// This was the body of xtfe's main(), and it moved here the moment a second
// tool needed it: `xcc`, the driver written in xtc, runs exactly this and then
// keeps going into the optimiser and a back end.
//
// Two copies of a pipeline whose stages must agree about pointer width, vtable
// shape and which targets carry an itable is precisely the drift this project
// keeps finding, so there is ONE copy and both tools call it. The CLI stays
// with each tool — xtfe takes the front end's own small flag set, xcc takes the
// driver's — because that is the part that genuinely differs.

#import "Foundation.xc"
#import "Stdio.xc"
#import "Files.xc"
#import "Process.xc"
#import <External>
#import "Bundle.xc"
#import <TokenType>
#import "TokenTypeDefs.xc"
#import <Token>
#import <Lexer>
#import <FloatEncoding>
#import <MacroDef>
#import <Target>
#import <Preprocessor>
#import <Node>
#import "NodeDefs.xc"
#import <Parser>
#import <AstDump>
#import <XcParser>   // --emit-ast (#1728)
#import <Mangle>
#import <Iface>
#import <IfaceWrite>
#import <Origins>
#import <Dwarf> // …and a C library's own DWARF, when it has no iface
#import "DwarfDefs.xc"
#import <Analyze>
#import <Types>
#import <Sema>
#import <Vtable>
#import <Ir>
#import "IrDefs.xc"
#import <LowerBase>
#import <Lower>
#import <Designable>
#import <OptBase>
#import <Opt>
#import "OptDefs.xc"

// -g resolves a relative source path against the working directory.
u8* getcwd(u8* buf, u64 size);

// has to be built TWICE (once to find `%@`, once for real) and the two must be
// built identically or the gate is decided against a different program.
class FeOptions
    {
    String* _input;
    String* _output;
    String* _abiId;     // the library's class-layout id (#1572)
    String* _target;      // arm64 / arm9 / atarist / x86_64 / win64 / xt6502
    String* _libPlatform; // ios / ios-sim: the platform LAYER searched before the arch tree (iOS.md stage 4)
    TargetRow* _targetRow; // the target-table row the driver chose, or 0 (a standalone front end)
    String* _home;        // -H, or 0 for the search list
    Array* _incs;
    Array* _stdlibs; // the standard library's dirs among _incs (bug 637)
    Array* _stdlibOnly; // standard-library dirs only standard-library files search (#1794)
    Array* _defs;
    Array* _libs; // -L dirs: `.xtc.iface` side files resolve here
    bool _verbose;
    bool _boundsCheck; // subscripts checked: -fbounds-check or -fbounds-check=light
    bool _checkFreed;  // -fcheck-freed: freed objects kept and marked, every use checked (#2000)
    // The one xc file of a several-source line whose other files are C or
    // C++ (--closed-world): an object, its tables numbered per class with
    // every slot, but no other module can subclass its classes (#1565).
    bool _closedWorld;
    bool _noParFuse;   // -fno-par-fuse: adjacent par blocks are never fused (#147)
    bool _noParChain;  // -fno-par-chain: adjacent par blocks are not run as a chain (#862)
    // -fplugin-abi: a by-protocol plugin image (#1860): a unit's :ipc
    // protocols get the boundary entry points and their manifest records.
    // `xcc --bundle` passes it; nothing else does.
    bool _pluginAbi;
    bool _pureProgram; // the driver links an executable of xc alone (#15: residency learned by default)
    bool _boundsReport; // -fbounds-check: the debug build (frames kept, a symbolised backtrace)
    bool _debugInfo;   // -g: source locations on the IR, for the line tables
    i32 _threadSafeArc; // -f[no-]thread-safe-arc: 1 on, 0 off, -1 decide per module
    bool _noClassArena; // arm9 linked by gcc (--no-self-host): its generated runtime has no class-array arena (#636)
    bool _parKernelsAll; // -fpar-kernels=all: every GPU kernel form in every par block
    bool _parCpuOnly;    // --par-devices=cpu: no GPU kernel, main locks the runtime to the CPU (#1995)
    bool _parAuto;       // --par-style auto|threads|gpu (the default auto): a plain range loop becomes a par block where its shape allows
    u32 _parDeviceDefault; // --par-style's device for a block with no :device: 1 the CPU, 2 the GPU, 0 the run's choice
    bool _parAutoImport; // --par-style=auto wraps a loop in a program without Par.xc: import it
    bool _parAutoDemoted; // …and par-check then demoted every block it made: the unit is parsed once more without the runtime (#1709)
    bool _tensorImport;  // the unit uses a tensor type: TensorStorage.xc is imported
    bool _secretImport;  // the unit declares a secret: Memory.xc is imported (#1605)
    bool _foundationLib; // --foundation-lib: an xc program takes the standard library from libRuntimeSupport (#566)
    bool _emitPython;    // --emit-python: the library and a ctypes module beside it (#774)
    bool _tensorFuse;    // optimising: a tensor temporary fused into its reader
    bool _classArenaImport; // m68k: the unit takes `&arr[i]`, so ClassArena.xc is imported (#636)
    bool _parMatmul;     // a grid block may be a matrix product: PAR_MATMUL is 1
    Array* _tensorKernels; // the kernels of its tensor expressions (signatures), sema's ask
    Array* _tensorRegions; // its tensor statements to write as regions (#2116), sema's ask
    // Sema found a call to Object.className() or Object.newInstanceOfClass():
    // the class-name table is on (injectClassNames, and the restart in lower).
    bool _classNames;
    // Sema found a printf-family format holding `%@`: HAS_ATFMT is 1 (lower).
    bool _atFormat;
    // Sema found a small float: its routine files (1 FloatPack.xc, 2
    // FloatPackKinds.xc), imported at the end of the entry file (lower).
    u32 _packRoutines;
    u32 _goalDefault;    // -fgoal=: the unit's default goal (0 built-in, 1 speed, 2 accuracy); a #goal overrides it
    bool _emitIface;   // compute the module interface (--emit-lib, -c, --emit-iface)
    bool _emitAst;     // --emit-ast: the root file's tree as JSON, and stop (#1728)
    // …and, SEPARATELY, whether this is a LIBRARY build. The two used to be one
    // flag, so `--emit-iface` — which only asks what the source declares —
    // silently switched the slot numbering into library mode and reported a
    // numbering no build of this module would ever use. The reference keeps
    // them apart: `--emit-lib` and `-c` are library builds, `--emit-iface` is
    // a question.
    bool _libraryBuild;
    bool _emitLib;
    // libRuntime (owner, 2026-11-03). Building it: the standard-library files
    // it is made of (Runtime.list), else 0. A program: the directory holding
    // the target's prebuilt libRuntime, imported ahead of everything, else 0
    // (the runtime's files are then compiled in as source).
    Array* _runtimeMembers;
    String* _runtimeLibDir;
    String* _runtimeLibFile;
    // win64 (#1642): the libRuntime a program takes only once it turns out
    // to import an xc library, and the define that says so; else 0.
    String* _pendingRuntimeLibFile;
    String* _pendingRuntimeDef;
    bool _runtimeAllStd;        // building libRuntimeSupport (#278)
    Array* _preProvided;        // std files a library provides, skipped from the start (#1695)
    Array* _privateDirs;        // --private: a library's files whose declarations its clients do not see (#1728)
    Map* _takenStd;             // …of which, taken from a library's copy, library file name -> Array@ of files (#1762)
    Array* _preCarried;         // …and those one carries as source, never this library's own
    bool _noPlatformPrelude;    // ...and a C program's stub that takes it
    // …and whether it is `-c` in particular: an object without `main` leaves
    // the class-name root (`_xtc_class_new`) to the module that has it.
    bool _compileOnly;
    // …but the root all the same: the one xc file of a several-source line
    // linked without a shared libRuntime, whose `main` may be a C file's.
    bool _classRoot;
    // This module's class table function (`_xtc_cnew_<hash>`), or 0; written
    // into the interface as `classTable`.
    String* _classTable;
    bool _analyze;      // -Wanalyze: run the static analyser
    String* _ifaceJson; // …and where it lands
    String* _originsText; // a -c object's definition origins (#663), or null
    Array* _libsOwn;    // of String@: those of _neededLibs a file of the program imports (#786), or 0
    Array* _neededLibs; // the library FILES `#import <X>` resolved to, for the
                        //   driver: a wasm app's loader has to name the
                        //   modules it will fetch, and only the preprocessor
                        //   knows which ones the source asked for
    String* _migrate;   // --migrate=<base>:<to> — compile as if the library
                        //   were still <base>, so a call whose MEANING changed
                        //   between the two fails loudly instead of quietly
                        //   resolving to the new one. 0 when not asked for.
    bool _libcReferenced; // the module names a function of the auto-imported libc
    String* _ppOut;     // -E <path>: where the preprocessed source goes, or 0
    Map* _callSites;    // callee symbol -> "file:line:col" of its first call

    void init(void)
        {
        _callSites = new Map();
        _ppOut = (String*)0;
        _emitIface = false;
        _emitAst = false;
        _libraryBuild = false;
        _runtimeMembers = (Array*)0;
        _runtimeLibDir = (String*)0;
        _runtimeLibFile = (String*)0;
        _pendingRuntimeLibFile = (String*)0;
        _pendingRuntimeDef = (String*)0;
        _runtimeAllStd = false;
        _preProvided = new Array();
        _privateDirs = new Array();
        _takenStd = new Map();
        _preCarried = new Array();
        _noPlatformPrelude = false;
        _emitLib = false;
        _compileOnly = false;
        _classRoot = false;
        _classTable = (String*)0;
        _analyze = false;
        _ifaceJson = (String*)0;
        _originsText = (String*)0;
        _neededLibs = new Array();
        _target = String.withCString("xt6502");
        _libPlatform = (String*)0;
        _targetRow = (TargetRow*)0;
        _incs = new Array();
        _stdlibs = new Array();
        _stdlibOnly = new Array();
        _defs = new Array();
        _libs = new Array();
        _verbose = false;
        _libcReferenced = false;
        _migrate = (String*)0;
        _boundsCheck = false;
        _boundsReport = false;
        _debugInfo = false;
        _threadSafeArc = (i32)-1;
        _parKernelsAll = false;
        _parAuto = true;
        _parDeviceDefault = (u32)0;
        _parAutoImport = false;
        _parAutoDemoted = false;
        _tensorImport = false;
        _secretImport = false;
        _classArenaImport = false;
        _parMatmul = false;
        _tensorKernels = (Array*)0;
        _tensorRegions = (Array*)0;
        _classNames = false;
        _atFormat = false;
        _packRoutines = (u32)0;
        _goalDefault = (u32)0;
        // par-auto is opt-in (-Wpar-auto): what --par-style=auto wrapped or demoted
        // is useful to see once, and noise in every build after.
        suppressWarning(String.withCString("par-auto"));
        // par-fields too (-Wpar-fields, #146): a report, not a problem.
        suppressWarning(String.withCString("par-fields"));
        // ct-audit too (-Wct-audit, #1040): a review list, not a problem.
        suppressWarning(String.withCString("ct-audit"));
        }

    String* input(void)
        {
        return _input;
        }
    String* output(void)
        {
        return _output;
        }
    String* target(void)
        {
        return _target;
        }
    String* home(void)
        {
        return _home;
        }
    Array* incs(void)
        {
        return _incs;
        }
    Array* stdlibs(void)
        {
        return _stdlibs;
        }
    Array* stdlibOnly(void)
        {
        return _stdlibOnly;
        }
    Array* defs(void)
        {
        return _defs;
        }
    Array* libs(void)
        {
        return _libs;
        }
    bool verbose(void)
        {
        return _verbose;
        }
    String* migrate(void)
        {
        return _migrate;
        }
    bool boundsCheck(void)
        {
        return _boundsCheck;
        }
    bool closedWorld(void)
        {
        return _closedWorld;
        }
    void setClosedWorld(bool b)
        {
        _closedWorld = b;
        }
    bool debugInfo(void)
        {
        return _debugInfo;
        }
    void setDebugInfo(bool b)
        {
        _debugInfo = b;
        }
    bool noClassArena(void)
        {
        return _noClassArena;
        }
    void setNoClassArena(bool v)
        {
        _noClassArena = v;
        }

    i32 threadSafeArc(void)
        {
        return _threadSafeArc;
        }
    bool analyze(void)
        {
        return _analyze;
        }
    void setAnalyze(bool b)
        {
        _analyze = b;
        }

    // `-Wno-<category>` suppressions, by the reference's category names. The
    // port accepted no -W flag at all and REJECTED `-Wno-anything` outright as
    // an unrecognised option — so a user following the documented advice got a
    // hard build failure from the shipped compiler while the reference quietly
    // did as asked (bug 211).
    Array* _wno;
    void suppressWarning(String* cat)
        {
        if (_wno == (Array*)0)
            _wno = new Array();
        _wno.add((Object*)String.withString(cat));
        }
    // -W<category>: a category that is off by default (par-auto) turned on.
    void enableWarning(String* cat)
        {
        if (_wno == (Array*)0)
            return;
        for (u32 i = (u32)0; i < _wno.count(); i = i + (u32)1)
            if (((String*)_wno.get(i)).equals(cat))
                {
                _wno.removeAt(i);
                return;
                }
        }
    bool warningSuppressed(String* cat)
        {
        if (_wno == (Array*)0 || cat == (String*)0)
            return false;
        for (u32 i = (u32)0; i < _wno.count(); i = i + (u32)1)
            if (((String*)_wno.get(i)).equals(cat))
                return true;
        return false;
        }
    bool emitAst(void) { return _emitAst; }
    void setEmitAst(bool b) { _emitAst = b; }
    bool emitIface(void)
        {
        return _emitIface;
        }
    void setEmitIface(bool b)
        {
        _emitIface = b;
        }
    bool libraryBuild(void)
        {
        return _libraryBuild;
        }
    // --emit-lib itself (libraryBuild is set for -c too): a shared library,
    // which exports its standard-library state (shareStdState).
    bool emitLib(void)
        {
        return _emitLib;
        }
    // A plugin bundle (--bundle): a library a host loads at run time.
    bool _bundle;
    bool bundle(void)
        {
        return _bundle;
        }
    // A plugin's plain build (--bundle-plain): its standard-library state is
    // its own, exported to no one, so no other image's copy replaces it (#1696).
    bool _privateStd;
    bool privateStd(void)
        {
        return _privateStd;
        }
    void setPrivateStd(bool b)
        {
        _privateStd = b;
        }
    void setBundle(bool b)
        {
        _bundle = b;
        }
    void setEmitLib(bool b)
        {
        _emitLib = b;
        }
    void setLibraryBuild(bool b)
        {
        _libraryBuild = b;
        }
    Array* runtimeMembers(void)
        {
        return _runtimeMembers;
        }
    void setRuntimeMembers(Array* a)
        {
        _runtimeMembers = a;
        }
    // Building libRuntime: the files it also carries for plugin hosts and their
    // plugins (RuntimeShared.list, #1853), or 0.
    Array* _runtimeShared;
    Array* runtimeShared(void)
        {
        return _runtimeShared;
        }
    void setRuntimeShared(Array* a)
        {
        _runtimeShared = a;
        }
    String* runtimeLibDir(void)
        {
        return _runtimeLibDir;
        }
    void setRuntimeLibDir(String* d)
        {
        _runtimeLibDir = d;
        }
    // The library itself, in that directory.
    String* runtimeLibFile(void)
        {
        return _runtimeLibFile;
        }
    void setRuntimeLibFile(String* f)
        {
        _runtimeLibFile = f;
        }
    // win64 (#1642): a program takes libRuntime.dll only when it imports an
    // xc library (a library always does), so one that imports none stays a
    // standalone .exe. The driver leaves the runtime pending; the front end
    // takes it, and starts again, at the first xc library it imports.
    String* pendingRuntimeLibFile(void)
        {
        return _pendingRuntimeLibFile;
        }
    void setPendingRuntime(String* f, String* def)
        {
        _pendingRuntimeLibFile = f;
        _pendingRuntimeDef = def;
        }
    void takePendingRuntime(void)
        {
        _runtimeLibFile = _pendingRuntimeLibFile;
        _runtimeLibDir = _pendingRuntimeLibFile.deletingLastPathComponent();
        defs().add((Object*)_pendingRuntimeDef);
        _pendingRuntimeLibFile = (String*)0;
        _pendingRuntimeDef = (String*)0;
        }
    // libRuntimeSupport (#278): the par runtime with every standard-library
    // file it reaches as its own, for the LLVM-IR languages. Built and taken
    // with no platform prelude, whose files would otherwise be read as source
    // ahead of the library.
    bool runtimeAllStd(void)
        {
        return _runtimeAllStd;
        }
    // The standard-library files an imported library provides that the unit
    // reads before it names the library (#1695): skipped from the start.
    Array* preProvided(void)
        {
        return _preProvided;
        }
    // --private <dir>, as given: a library's declarations from
    // files under them are private, as those of the standard-library files it
    // uses privately are (#1674): its interface lists them in `stdDecls` with
    // the file `<private>`, which no client can import (#1728).
    Array* privateDirs(void)
        {
        return _privateDirs;
        }
    // …and of those, the files taken from a library's copy because this
    // unit's declare otherwise: library file name -> the files (#1762).
    Map* takenStd(void)
        {
        return _takenStd;
        }
    // …and those an imported library carries as source, which a library being
    // built takes as source too, not as its own.
    Array* preCarried(void)
        {
        return _preCarried;
        }
    void setRuntimeAllStd(bool b)
        {
        _runtimeAllStd = b;
        }
    bool noPlatformPrelude(void)
        {
        return _noPlatformPrelude;
        }
    void setNoPlatformPrelude(bool b)
        {
        _noPlatformPrelude = b;
        }
    bool compileOnly(void)
        {
        return _compileOnly;
        }
    void setCompileOnly(bool b)
        {
        _compileOnly = b;
        }
    bool classRoot(void)
        {
        return _classRoot;
        }
    void setClassRoot(bool b)
        {
        _classRoot = b;
        }
    String* classTable(void)
        {
        return _classTable;
        }
    void setClassTable(String* t)
        {
        _classTable = t;
        }
    String* ifaceJson(void)
        {
        return _ifaceJson;
        }
    void setIfaceJson(String* j)
        {
        _ifaceJson = j;
        }

    String* originsText(void)
        {
        return _originsText;
        }

    void setOriginsText(String* t)
        {
        _originsText = t;
        }
    Array* neededLibs(void)
        {
        return _neededLibs;
        }
    // The auto-imported libc was named by the module (arm9), so the object's
    // `.xtc.needs` lists it first, as the reference's does.
    bool libcReferenced(void)
        {
        return _libcReferenced;
        }
    void setLibcReferenced(bool v)
        {
        _libcReferenced = v;
        }
    Array* ownLibs(void)
        {
        return _libsOwn;
        }
    void setOwnLibs(Array* a)
        {
        _libsOwn = a;
        }
    void setNeededLibs(Array* a)
        {
        _neededLibs = a;
        }
    Map* callSites(void)
        {
        return _callSites;
        }
    void setCallSites(Map* m)
        {
        _callSites = m;
        }

    void setInput(String* s)
        {
        _input = s;
        }
    void setOutput(String* s)
        {
        _output = s;
        }
    // The class-layout id of the library being built (#1572), or null.
    String* abiId(void)
        {
        return _abiId;
        }
    void setAbiId(String* s)
        {
        _abiId = s;
        }
    void setTarget(String* s)
        {
        _target = s;
        }
    // The row the driver handed over, or, for a front end run on its own (the
    // diff harnesses), the one its target, platform layer and a
    // -DPLATFORM_android name — as the reference's effectiveTarget finds it.
    TargetRow* targetRow(void)
        {
        if (_targetRow != (TargetRow*)0)
            return _targetRow;
        if (_libPlatform != (String*)0)
            return Targets.find(_libPlatform);
        return Targets.find(target());
        }
    void setTargetRow(TargetRow* r)
        {
        _targetRow = r;
        }
    String* libPlatform(void)
        {
        return _libPlatform;
        }
    void setLibPlatform(String* s)
        {
        _libPlatform = s;
        }
    void setHome(String* s)
        {
        _home = s;
        }
    void setVerbose(bool v)
        {
        _verbose = v;
        }
    void setMigrate(String* m)
        {
        _migrate = m;
        }
    bool noParFuse(void)
        {
        return _noParFuse;
        }
    void setNoParFuse(bool b)
        {
        _noParFuse = b;
        }
    bool noParChain(void)
        {
        return _noParChain;
        }
    void setNoParChain(bool b)
        {
        _noParChain = b;
        }
    bool pluginAbi(void)
        {
        return _pluginAbi;
        }
    void setPluginAbi(bool b)
        {
        _pluginAbi = b;
        }
    bool checkFreed(void)
        {
        return _checkFreed;
        }
    void setCheckFreed(bool b)
        {
        _checkFreed = b;
        }
    void setBoundsCheck(bool b)
        {
        _boundsCheck = b;
        }
    bool pureProgram(void)
        {
        return _pureProgram;
        }
    void setPureProgram(bool b)
        {
        _pureProgram = b;
        }
    bool boundsReport(void)
        {
        return _boundsReport;
        }
    void setBoundsReport(bool b)
        {
        _boundsReport = b;
        }
    String* preprocessedPath(void)
        {
        return _ppOut;
        }
    void setPreprocessedPath(String* p)
        {
        _ppOut = p;
        }
    void setThreadSafeArc(i32 mode)
        {
        _threadSafeArc = mode;
        }
    bool parKernelsAll(void)
        {
        return _parKernelsAll;
        }
    bool parCpuOnly(void)
        {
        return _parCpuOnly;
        }
    void setParCpuOnly(bool b)
        {
        _parCpuOnly = b;
        }
    void setParKernelsAll(bool b)
        {
        _parKernelsAll = b;
        }
    bool parAuto(void)
        {
        return _parAuto;
        }
    u32 parDeviceDefault(void)
        {
        return _parDeviceDefault;
        }
    void setParDeviceDefault(u32 d)
        {
        _parDeviceDefault = d;
        }
    void setParAuto(bool b)
        {
        _parAuto = b;
        }
    bool parAutoImport(void)
        {
        return _parAutoImport;
        }
    void setParAutoImport(bool b)
        {
        _parAutoImport = b;
        }
    bool parAutoDemoted(void)
        {
        return _parAutoDemoted;
        }
    void setParAutoDemoted(bool b)
        {
        _parAutoDemoted = b;
        }
    bool tensorImport(void)
        {
        return _tensorImport;
        }
    bool parMatmul(void)
        {
        return _parMatmul;
        }
    void setParMatmul(bool b)
        {
        _parMatmul = b;
        }
    void setTensorImport(bool b)
        {
        _tensorImport = b;
        }
    bool foundationLib(void)
        {
        return _foundationLib;
        }
    void setFoundationLib(bool b)
        {
        _foundationLib = b;
        }
    // Optimising: a tensor temporary is fused into its reader (Sema).
    bool tensorFuse(void)
        {
        return _tensorFuse;
        }
    void setTensorFuse(bool b)
        {
        _tensorFuse = b;
        }
    bool emitPython(void)
        {
        return _emitPython;
        }
    void setEmitPython(bool b)
        {
        _emitPython = b;
        }
    bool secretImport(void)
        {
        return _secretImport;
        }
    void setSecretImport(bool b)
        {
        _secretImport = b;
        }
    bool classArenaImport(void)
        {
        return _classArenaImport;
        }
    void setClassArenaImport(bool b)
        {
        _classArenaImport = b;
        }
    Array* tensorKernels(void)
        {
        return _tensorKernels;
        }
    void setTensorKernels(Array* a)
        {
        _tensorKernels = a;
        }
    Array* tensorRegions(void)
        {
        return _tensorRegions;
        }
    void setTensorRegions(Array* a)
        {
        _tensorRegions = a;
        }
    bool classNames(void)
        {
        return _classNames;
        }
    bool atFormat(void)
        {
        return _atFormat;
        }
    void setAtFormat(bool b)
        {
        _atFormat = b;
        }
    void setClassNames(bool b)
        {
        _classNames = b;
        }
    u32 packRoutines(void)
        {
        return _packRoutines;
        }
    void setPackRoutines(u32 r)
        {
        _packRoutines = r;
        }
    u32 goalDefault(void)
        {
        return _goalDefault;
        }
    void setGoalDefault(u32 g)
        {
        _goalDefault = g;
        }
    }

    class Frontend
    {
    void init(void)
        {
        }

    // The targets whose images share the state of the standard-library files
    // they carry (#1696): Mach-O (arm64 macOS, iOS) and ELF (x86-64 and arm64
    // Linux, Android), whose loaders bind every image's uses of a symbol to
    // one definition, and
    // win64, whose plugin hosts and plugins bind to libRuntime.dll's copy.
    static bool sharesStdState(TargetRow* r)
        {
        if (r == (TargetRow*)0)
            return false;
        // arm64 Linux and Android: ELF, as x86-64 Linux, whose loaders bind
        // every image's uses of a symbol to its first definition (#1696).
        if (r.cpu().equals(String.withCString("arm64")))
            return r.os().equals(String.withCString("macos")) || r.os().equals(String.withCString("ios"))
                || r.os().equals(String.withCString("linux")) || r.os().equals(String.withCString("android"));
        return r.cpu().equals(String.withCString("x86_64"))
            && (r.os().equals(String.withCString("linux")) || r.os().equals(String.withCString("windows")));
        }

    // The targets whose LIBRARIES share that state with each other (#1696):
    // those above, and wasm32, whose libraries share the program's memory. A
    // web plugin has a memory of its own, so wasm32 shares nothing with one.
    static bool sharesLibStdState(TargetRow* r)
        {
        return Frontend.sharesStdState(r) || (r != (TargetRow*)0 && r.cpu().equals(String.withCString("wasm32")));
        }

    // Whether every library the program imported is xcc's runtime itself
    // (libRuntime) or an xc library built of xc alone (its interface says
    // `pure`): any other may be C (#import <tls>, GTK, a framework) that hands
    // the program's buffers to the system, so it makes the program not all
    // xc (#15).
    static bool onlyRuntimeLibs(FeOptions* o)
        {
        Array* own = o.ownLibs();
        // arm9's libc is auto-imported, not `#import`ed: a module naming any
        // of its functions calls C, as the reference counts it.
        if (o.libcReferenced())
            return false;
        Array* nl = o.neededLibs();
        for (u32 i = (u32)0; nl != (Array*)0 && i < nl.count(); i = i + (u32)1)
            {
            String* p = (String*)nl.get(i);
            // Only the standard library imports it (#786): not the program's.
            bool ownImport = own == (Array*)0;
            for (u32 k = (u32)0; own != (Array*)0 && k < own.count() && !ownImport; k = k + (u32)1)
                if (((String*)own.get(k)).equals(p))
                    ownImport = true;
            if (!ownImport)
                continue;
            if (!p.lastPathComponent().hasPrefix(String.withCString("libRuntime.")) && !IfaceImport.pureOf(p))
                return false;
            }
        return true;
        }

    // Whether a library the program links was built with --par-devices=cpu
    // (its interface says `"parDevices": "cpu"`): the program then takes the
    // CPU lock too, so the library stays CPU-only in any client (#1995).
    static bool cpuOnlyLib(FeOptions* o)
        {
        Array* nl = o.neededLibs();
        for (u32 i = (u32)0; nl != (Array*)0 && i < nl.count(); i = i + (u32)1)
            if (IfaceImport.parCpuOf((String*)nl.get(i)))
                return true;
        return false;
        }

    // Source in, IR module out. 0 on a failure that has already been reported.
    // The process's working directory, which a relative source path is taken
    // against for -g — what the reference reads from NSFileManager.
    static String* workingDirectory(void)
        {
        u8* buf = new u8[(u32)4096];
        u8* got = getcwd(buf, (u64)4096);
        if (got == (u8*)0)
            return String.withCString("");
        return String.withCString(buf);
        }

    // The tensor class names (`__tensor_<T>_<R>`) a text holds: an imported
    // interface's, in order of first appearance. As the reference's
    // tensorNamesInText.
    static Array* tensorNamesInText(String* text)
        {
        Array* out = new Array();
        String* key = String.withCString("__tensor_");
        u32 n = text.byteLength();
        u32 at = text.byteIndexOf(key, (u32)0);
        while (at != String.notFound())
            {
            u32 e = at + (u32)9;
            while (e < n)
                {
                u8 c = text.byteAt(e);
                if (!((c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9') || c == (u8)'_'))
                    break;
                e = e + (u32)1;
                }
            // A whole name only: not a run inside a longer one, such as an
            // overload's symbol (`OvLib$n__C__tensor_f16_2_C__tensor_i32_1`),
            // whose tail read as a class whose element type was
            // `f16:pack(2, C)` (#1702). Its parameters' types are in the text
            // on their own. As the reference.
            u8 b = at > (u32)0 ? text.byteAt(at - (u32)1) : (u8)' ';
            bool whole = !((b >= (u8)'a' && b <= (u8)'z') || (b >= (u8)'A' && b <= (u8)'Z')
                           || (b >= (u8)'0' && b <= (u8)'9') || b == (u8)'_');
            String* nm = text.substringBytes(at, e - at);
            if (whole && Parser.tensorClassSource(nm) != (String*)0)
                {
                bool have = false;
                for (u32 q = (u32)0; q < out.count(); q = q + (u32)1)
                    if (((String*)out.get(q)).equals(nm)) have = true;
                if (!have) out.add((Object*)nm);
                }
            at = text.byteIndexOf(key, e);
            }
        return out;
        }

    // The program's tree, kept until the optimiser has run (#1989).
    static Node* _tree;

    // Take the program's tree apart: nothing reads it once the optimiser has
    // run, not even the kernel printers its outliner calls, and what the
    // analysis' tables still hold then keeps no subtree alive through code
    // generation and assembly (#1989).
    static void releaseTree(void)
        {
        Node.dismantle(_tree);
        _tree = (Node*)0;
        }

    static IRModule* lower(FeOptions* o)
        {
        o.setClassNames(false);
        o.setAtFormat(false);
        o.setPackRoutines((u32)0);
        return Frontend.lowerUnit(o);
        }

    // One pass of the front end. It starts again from the top, with an option
    // turned on, when the program turns out to need what that option adds:
    // the par runtime (after the parse), and the class-name table and Stdio's
    // `%@` support (after sema). Anything said before such a restart is held
    // in `early` and dropped by it, so each message prints once.
    // XC_PAR_AUTO_TRACE is printed by the pass that is kept: when the parse
    // fails, else after sema's own start-again (a small float, a `%@` or a
    // class-name call started the unit again after the trace had been
    // printed, so every loop was listed twice). As the reference.
    static void printAutoTrace(Parser* parser)
        {
        if (parser.parAutoTrace() == (Array*)0)
            return;
        for (u32 t = 0; t < parser.parAutoTrace().count(); t++)
            {
            String* tl = String.withString((String*)parser.parAutoTrace().get(t));
            tl.appendByte(10);
            Stdio.error(tl);
            }
        }

    // Whether the unit declares a library's public global itself (#1635):
    // true when it does (so the library's declaration is not added); an
    // `extern` of another type, or a definition, is reported and stops the
    // compile. As the reference.
    static bool ownGlobalMeets(Node* program, Node* lib, String* source)
        {
        String* libName = source != (String*)0 ? source.lastPathComponent() : String.withCString("its library");
        for (u32 k = (u32)0; k < program.kidCount(); k = k + (u32)1)
            {
            Node* d = program.kid(k);
            if (d.kind() != (u16)nkVariableDecl || d.hasFlag((u32)NF_EXTERNAL) || d.name() == (String*)0
                || !d.name().equals(lib.name()))
                continue;
            String* msg = (String*)0;
            if (!d.hasFlag((u32)NF_EXTERN) || d.kidCount() > (u32)0)
                msg = String.withFormat("'%s' is a global of %s; this defines it again",
                                        d.name().cString(), libName.cString());
            else if (d.op() == (String*)0 || !d.op().equals(lib.op()))
                msg = String.withFormat("'%s' is a %s in %s; this declares it a %s",
                                        d.name().cString(), lib.op().cString(), libName.cString(),
                                        d.op() == (String*)0 ? "?" : d.op().cString());
            if (msg == (String*)0)
                return true;
            Frontend.printDiagnostic(String.withFormat("%s:%u:%u: error: %s",
                                                       d.file() != (String*)0 ? d.file().cString() : "?",
                                                       d.line(), d.col(), msg.cString()));
            driverExit((i32)1);
            return true;
            }
        return false;
        }

    // Whether the unit imported the standard library's Plugin.xc: it can load
    // xc code at run time.
    static bool importsPlugin(Preprocessor* pp)
        {
        Array* names = pp.stdImports();
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            if (((String*)names.get(i)).equals(String.withCString("Plugin.xc")))
                return true;
        return false;
        }
    // A plugin host (a program that imports Plugin.xc, its own or a library's:
    // a UXKit app's is libUXKit's), a plugin's build that shares libRuntime
    // (--bundle), or a library (--emit-lib) that compiles one of those files, on a target that
    // shares state: it sees, and binds to, the files libRuntime carries for
    // plugin hosts and their plugins (#1853). A library that provides one
    // (libUXKit's RunLoop.xc) then keeps no copy of its own, so its clients,
    // a plugin host among them, share libRuntime's with their plugins (#1908).
    // Every other unit, and a plugin's plain build, keeps its own copies.
    static bool pluginUnit(FeOptions* o, Preprocessor* pp)
        {
        if (!Frontend.sharesStdState(o.targetRow()) || o.runtimeMembers() != (Array*)0 || o.privateStd())
            return false;
        return o.bundle() || (o.emitLib() && Frontend.compilesPluginShared(o, pp)) || Frontend.importsPlugin(pp)
            || pp.requestedProvided().contains((Hashable*)String.withCString("Plugin.xc"));
        }
    // Whether the unit compiles one of the files its libRuntime carries for
    // plugin hosts and their plugins (libUXKit's RunLoop.xc): a library that
    // does not is left as it was.
    static bool compilesPluginShared(FeOptions* o, Preprocessor* pp)
        {
        if (o.runtimeLibFile() == (String*)0)
            return false;
        Array* ps = IfaceImport.pluginSharedOf(o.runtimeLibFile());
        for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
            if (pp.allSpellingsOf((String*)ps.get(i)).count() > (u32)0)
                return true;
        return false;
        }
    // The standard-library files `take` of the library `lib`, whose
    // declarations differ from the library's copy (#1762): the unit again,
    // each of them skipped from the start and its declarations taken from
    // the library's `bindableDecls`, as a provided file's are.
    static IRModule* takeStdAndRestart(FeOptions* o, String* lib, Array* take)
        {
        String* ln = lib.lastPathComponent();
        Array* had = (Array*)o.takenStd().get((Hashable*)ln);
        if (had == (Array*)0)
            {
            had = new Array();
            o.takenStd().set((Hashable*)ln, (Object*)had);
            }
        for (u32 k = (u32)0; k < take.count(); k = k + (u32)1)
            {
            had.add(take.get(k));
            o.preProvided().add(take.get(k));
            }
        return Frontend.lowerUnit(o);
        }

    static IRModule* lowerUnit(FeOptions* o)
        {
        resolveIncludePaths(o);
        // The optimiser tells the library's code from the program's by where
        // its source is (--par-style=auto leaves the library alone).
        String* libRoot = supportRoot(o);
        if (libRoot != (String*)0)
            IRDbg.setLibRoot(libRoot);
        if (o.verbose())
            {
            Stdio.printf("xc-fe: platform: %s\n", platformOf(o).cString());
            Stdio.printf("xc-fe: include search paths:\n");
            for (u32 i = (u32)0; i < o.incs().count(); i = i + (u32)1)
                Stdio.printf("xc-fe:   %s\n", ((String*)o.incs().get(i)).cString());
            }

        // The `%@` gate: Stdio pulls in the Object root for `%@` →
        // description() dispatch only when the program passes a format that
        // holds one, in its own code or an imported file's. Sema finds that
        // (Sema.usesAtFormat), so the first pass is built without it and the
        // restart after sema turns it on.
        Preprocessor* pp = buildPP(o);
        pp.define(String.withCString("HAS_ATFMT"),
                  String.withCString(o.atFormat() ? "1" : "0"));
        // The GPU runtimes' tiled matrix kernel (ParGemmGpu.xc) is compiled
        // in only for a unit with a grid block that may be a matrix product
        // (the restart after the parse), and always into libRuntime. As the
        // reference.
        pp.define(String.withCString("PAR_MATMUL"),
                  String.withCString(o.parMatmul() || o.runtimeMembers() != (Array*)0 ? "1" : "0"));

        String* source = pp.preprocessFile(o.input());
        IfaceImport.setPluginUnit(Frontend.pluginUnit(o, pp));
        // A library the unit named provides standard-library files the unit
        // had read as source before it (`#import "Deflate.xc"` above `#import
        // <Lib>`): again, with them skipped from the first, so the unit has
        // the library's copy alone, not a second (#1695). As the reference.
        // …and a library being built had taken as its own a file a library it
        // names later carries as source: again, leaving it source from the first.
        if (pp.errors().count() == (u32)0
            && (pp.lateProvided().count() > (u32)0 || pp.lateCarried().count() > (u32)0))
            {
            for (u32 k = (u32)0; k < pp.lateProvided().count(); k = k + (u32)1)
                o.preProvided().add(pp.lateProvided().get(k));
            for (u32 k = (u32)0; k < pp.lateCarried().count(); k = k + (u32)1)
                o.preCarried().add(pp.lateCarried().get(k));
            return Frontend.lowerUnit(o);
            }
        // A program that can load xc code at run time shares the runtime with
        // it: one that imports Plugin, as one that imports an xc library
        // (below). Only win64 has it pending; elsewhere a program takes it
        // already. As the reference.
        if (pp.errors().count() == (u32)0 && o.pendingRuntimeLibFile() != (String*)0
            && o.runtimeLibFile() == (String*)0 && Frontend.importsPlugin(pp))
            {
            o.takePendingRuntime();
            return Frontend.lowerUnit(o);
            }
        // What this pass says before the parse is held here and printed after
        // it, once --par-style=auto has decided not to start again. A restart
        // drops it, as the reference truncates its diagnostics to the mark, so
        // each warning prints once (#294). Every exit before then prints it.
        Array* early = new Array();
        // Preprocessor warnings are "<category>\t<diagnostic>", filtered by
        // `-Wno-<category>` as the parser's are.
        for (u32 w = (u32)0; w < pp.warnings().count(); w = w + (u32)1)
            {
            String* raw = (String*)pp.warnings().get(w);
            u32 tab = raw.indexOfByte((u8)9);
            if (tab == String.notFound())
                continue;
            if (tab > (u32)0 && o.warningSuppressed(raw.substringBytes((u32)0, tab)))
                continue;
            Frontend.holdEarly(early, raw.substringFromByte(tab + (u32)1), true);
            }
        // PREPROCESSOR errors are errors. They were collected and thrown away
        // here — the same shape as bug 077 one stage later — so a missing
        // `#import` produced no message, exit 0 and a binary built without the
        // declarations it asked for. The first symptom was a parse error
        // pointing at a line that used the missing type, forty lines away.
        if (pp.errors().count() > (u32)0)
            {
            Frontend.flushEarly(early);
            for (u32 e = (u32)0; e < pp.errors().count(); e = e + (u32)1)
                Frontend.printDiagnostic((String*)pp.errors().get(e));
            driverExit((i32)1);
            return (IRModule*)0;
            }
        if (source == 0)
            {
            Frontend.flushEarly(early);
            Stdio.printf("xc-fe: error: cannot read '%s'\n", o.input().cString());
            driverExit((i32)1);
            return (IRModule*)0;
            }
        // -E <path>: the text the lexer is about to see, platform prelude and
        // every import expanded. Written here, after the preprocessor has
        // reported its errors and before anything else runs, so a failure
        // further on still leaves it behind to look at.
        if (o.preprocessedPath() != (String*)0 && !Files.writeText(o.preprocessedPath(), source))
            {
            Frontend.flushEarly(early);
            Stdio.printf("xcc: error: cannot write -E output to '%s'\n",
                         o.preprocessedPath().cString());
            driverExit((i32)1);
            return (IRModule*)0;
            }

        Lexer* lex = Lexer.with(source, o.input());
        Array* tokens = lex.tokenise();
        // A LEXICAL error stops the compile, and says so. The lexer kept only a
        // count and nothing ever read it, so `"\x80"` — which the reference
        // rejects outright — was detected here and silently discarded, taking
        // the byte with it (bug 212). Reported before the parse, because a
        // parser fed a token stream the lexer already disowned produces noise,
        // not information.
        if (lex.diagnostics().count() > (u32)0)
            {
            Frontend.flushEarly(early);
            for (u32 e = (u32)0; e < lex.diagnostics().count(); e = e + (u32)1)
                Frontend.printDiagnostic((String*)lex.diagnostics().get(e));
            driverExit((i32)1);
            return (IRModule*)0;
            }
        Parser* parser = Parser.with(tokens);
        // Loops become blocks only where a block has threads to run on: the
        // arm64, x86-64, win64 and wasm32 back ends (xt6502, the Atari and
        // arm9 run a block serially). As the reference.
        parser.setParAuto(o.parAuto() && layoutRow(o).threads() && !o.emitAst());
        parser.setParDeviceDefault(o.parDeviceDefault());
        parser.setParNoFuse(o.noParFuse());
        parser.setParNoChain(o.noParChain());
        parser.setPluginAbi(o.pluginAbi());
        // XC_PAR_AUTO_TRACE=1: a line on stderr for each loop --par-style=auto
        // looks at, what it decided and why. As the reference.
        String* trace = Platform.env(String.withCString("XC_PAR_AUTO_TRACE"));
        parser.setParAutoTrace(trace.byteLength() > 0 && !trace.equals(String.withCString("0")));
        parser.setWebModules(layoutRow(o).cpu().equals(String.withCString("wasm32")));
        parser.setBridgeAllTensors(o.emitPython());
        parser.setGoalDefault(pp.goal() != (u32)0 ? pp.goal() : o.goalDefault());
        parser.setLibraryFiles(pp.libraryFiles());

        // Stage 3 of separate compilation: `#import <Mod>` resolved to a bare
        // `.xtc.iface` reconstructs the module's declarations (marked external)
        // and PREPENDS them, as the reference driver does; its slot numbering is
        // ADOPTED rather than re-derived. A binary library is a loud refusal —
        // the port has no Mach-O/ELF section readers, and compiling without the
        // imports would fail far from the cause.
        //
        // Read BEFORE the parse, and the imported names registered with the
        // parser (task #36) — the original's "an imported library's types are
        // registered before the parse begins". The parser's decl heuristics gate
        // on KNOWN type names now; without this an imported class in a
        // declaration reads as an expression.
        Array* adoptedSlots = new Array();   // of IfaceImport@, for sema
        Array* importedIfaces = new Array(); // of IfaceImport@, prepended below
        // The C libraries `#import <X>` named — every import that carries no
        // xtc interface. A library build records them in its own interface
        // (`cImports`), so a client re-reads those types from the C library
        // rather than from a copy (the reference's `cImportNames`).
        Array* cImports = new Array();
        // How many of the imports are XTC libraries (they carry an interface).
        // A C library read from DWARF does not count: nothing in it dispatches.
        u32 xtcImports = (u32)0;
        u32 foundationImports = (u32)0;
        Array* xtcLibs = new Array();   // their paths, in import order (shareStdState)
        Array* abiLibs = new Array();   // the xc LIBRARIES among them (not bare interfaces) (#1572)
        Array* abiIds = new Array();    // …and each one's class-layout id, "" for none
        // Their pure functions and methods (#1589): symbol -> the marker the
        // library defines for it. Only where a loader checks the markers.
        Map* pureImports = new Map();
        // Their own-index writers (#1774): symbol -> the marker, and symbol
        // -> the pairs (pointer argument, index argument), flat.
        Map* ownIdxImports = new Map();
        Map* ownIdxSums = new Map();
        String* pcpu = layoutRow(o).cpu();
        bool pureTarget = pcpu.equals(String.withCString("arm64")) || pcpu.equals(String.withCString("x86_64"));
        // The tensor classes an imported interface names: each module writes
        // its own (a library's interface does not carry them), so the client
        // writes them too, and they are types before the parse. As the
        // reference.
        Array* ifaceTensors = new Array();
            {
            Array* metas = importsWithStateOwners(pp.metadataImports());
            // Handed to the DRIVER: a wasm app's loader lists the modules it
            // will fetch, and `#import <X>` is the only place that is known.
            o.setNeededLibs(metas);
            // Which of them the program's own files import (#786): one only
            // the standard library imports (a system library its runtime
            // calls) does not make the program's arrays the system's.
            Array* own = new Array();
            for (u32 i = (u32)0; i < metas.count(); i = i + (u32)1)
                {
                String* mp = (String*)metas.get(i);
                Array* by = pp.importersOf(mp);
                bool mine = by == (Array*)0;
                for (u32 k = (u32)0; by != (Array*)0 && k < by.count() && !mine; k = k + (u32)1)
                    if (!IRDbg.isLibraryPath(IRDbg.canonicalPath((String*)by.get(k))))
                        mine = true;
                if (mine)
                    own.add((Object*)mp);
                }
            o.setOwnLibs(own);
            // The C libraries an imported xtc library's types come from, read
            // here for their types only (the link's libraries are the ones
            // recorded above).
            metas = withLibraryCImports(metas, pp, early);
            if (metas == (Array*)0)
                {
                Frontend.flushEarly(early);
                driverExit((i32)1);
                return (IRModule*)0;
                }
            for (u32 i = (u32)0; i < metas.count(); i = i + (u32)1)
                {
                String* mp = (String*)metas.get(i);
                // A system framework: linked, as -framework links it, and
                // declaring nothing — its functions are the program's own
                // bodyless prototypes.
                if (mp.hasPrefix(String.withCString("framework:")))
                    continue;
                    // `.wasm` is read directly — its interface lives in the module,
                    // in an `xtc.iface` custom section. Mach-O and ELF libraries
                    // still need their section readers, and until those exist the
                    // refusal is loud rather than a build without the imports.
                    // A win64 SYSTEM import library (mingw's libuser32.a,
                    // libcomdlg32.a …) carries no interface to read and is not
                    // meant to: every win64 program already has these, and what
                    // they declare comes from the ambient Platform.xc and the
                    // program's own prototypes. `#use <comdlg32>` only has to
                    // RESOLVE. Skipping it here is the same contract the bundled
                    // stubs had — they are three lines of comment each, existing
                    // solely so the name resolves — except that the real sysroot
                    // needs no file per library and cannot drift from what mingw
                    // actually exports.
                    //
                    // Scoped to the sysroot directory, not to `.a` generally: a
                    // stray archive somewhere else is still a loud refusal, because
                    // silently importing nothing from a library the user named is
                    // the failure this whole path exists to avoid.
                    {
                    String* sysDir = win64SysLibDir();
                    if (sysDir != (String*)0 && mp.hasPrefix(sysDir))
                        continue;
                    }
                if (!mp.hasSuffix(String.withCString(".xtc.iface")) && !mp.hasSuffix(String.withCString(".wasm")) && !mp.hasSuffix(String.withCString(".dylib")) && !mp.hasSuffix(String.withCString(".so")) && !mp.lowercased().hasSuffix(String.withCString(".dll")))
                    {
                    Frontend.flushEarly(early);
                    Stdio.printf("xc-fe: error: '%s' is a binary library; the ported "
                                 "front end reads .wasm modules, .dylib, .so and .dll "
                                 "libraries, and bare .xtc.iface files\n",
                                 mp.cString());
                    driverExit((i32)1);
                    return (IRModule*)0;
                    }
                IfaceImport.setNeedsV2(o.targetRow() != (TargetRow*)0 && o.targetRow().compactObjects());
                IfaceImport* im = IfaceImport.read(mp);
                if (im == 0)
                    cImports.add((Object*)cLibraryName(mp));
                else
                    {
                    xtcImports = xtcImports + (u32)1;
                    // The standard library taken from libRuntimeSupport
                    // (--foundation-lib, #566) does not switch the class-name
                    // table on: as from source, it is emitted only when the
                    // program asks for class names (a call of its own, or
                    // Coder.xc imported).
                    if (o.foundationLib() && o.runtimeLibFile() != (String*)0
                        && IRDbg.canonicalPath(mp).equals(IRDbg.canonicalPath(o.runtimeLibFile())))
                        foundationImports = foundationImports + (u32)1;
                    xtcLibs.add((Object*)mp);
                    if (!mp.hasSuffix(String.withCString(".xtc.iface")))
                        {
                        // win64: an xc library, so the program shares its
                        // runtime: take the pending libRuntime and start
                        // again, as libRuntime is read before every import.
                        if (o.pendingRuntimeLibFile() != (String*)0 && o.runtimeLibFile() == (String*)0
                            && !mp.lastPathComponent().hasPrefix(String.withCString("libRuntime")))
                            {
                            o.takePendingRuntime();
                            return Frontend.lowerUnit(o);
                            }
                        abiLibs.add((Object*)mp);
                        abiIds.add((Object*)(im.abi() != (String*)0 ? im.abi() : String.withCString("")));
                        for (u32 q = (u32)0; pureTarget && im.abi() != (String*)0 && q < im.pureSyms().count(); q = q + (u32)1)
                            {
                            String* ps = (String*)im.pureSyms().get(q);
                            pureImports.set((Hashable*)ps, (Object*)Frontend.pureMarker(im.abi(), ps));
                            }
                        Array* oks = im.ownIdx().allKeys();
                        for (u32 q = (u32)0; pureTarget && im.abi() != (String*)0 && q < oks.count(); q = q + (u32)1)
                            {
                            String* os = (String*)oks.get(q);
                            ownIdxImports.set((Hashable*)os, (Object*)Frontend.ownIdxMarker(im.abi(), os));
                            ownIdxSums.set((Hashable*)os, im.ownIdx().get((Hashable*)os));
                            }
                        }
                    }
                // No `.xtc.iface`? Then this is a library THIS compiler did not
                // build, and a C library describes itself in DWARF. That is
                // where its types come from — verbatim, which is the only way
                // they can be right: UXKit's binding header notes that a
                // hand-guessed `sizeof(theme)` would have smashed the heap,
                // because it is 19502 bytes (uxkit bug 034-D).
                if (im == 0)
                    {
                    Dwarf* dw = new Dwarf();
                    if (dw.read(mp, ptrWidthFor(o)))
                        {
                        im = new IfaceImport();
                        for (u32 k = (u32)0; k < dw.decls().count(); k = k + (u32)1)
                            {
                            // A C function: the C ABI, as the reference's
                            // isCImport (bug 626).
                            Node* dd = (Node*)dw.decls().get(k);
                            if (dd.kind() == (u16)nkFunctionDecl)
                                dd.addFlag((u32)NF_CABI);
                            im.decls().add((Object*)dd);
                            }
                        // A stripped C library with no separate debug file
                        // either: every call into it would otherwise fail on
                        // its own as an undeclared function. As the reference.
                        if (dw.decls().count() == (u32)0)
                            {
                            String* w = String.withCString("xcc: warning: '");
                            w.append(mp);
                            w.appendCString("' has no debug information, in the file or in a "
                                            "separate debug file, so its functions and types are unknown and a call "
                                            "to one needs a declaration; install the library's debug package "
                                            "(-dbgsym, -debuginfo) or set XCC_DEBUG_DIR to where its debug files are\n");
                            Frontend.holdEarly(early, w, false);
                            }
                        }
                    }
                if (im == 0)
                    {
                    // A FOREIGN library — one this compiler did not build —
                    // carries no `.xtc.iface`, and that is not an error: its
                    // declarations come from a source header the program
                    // imports, and the binary is only a link dependency. The
                    // loader tree's `libGEM.so` is a C library exactly like
                    // this, and refusing it made the arm9 umbrella build
                    // impossible while the reference built it without comment
                    // (uxkit bug 034-D).
                    //
                    // Said out loud, on stderr, because the other reading —
                    // an xtc library whose interface did not survive — looks
                    // identical here and fails much later, at the first call.
                    String* w = String.withCString("xc-fe: note: '");
                    w.append(mp);
                    w.appendCString("' carries no interface section; its "
                                    "declarations must come from an imported "
                                    "header. Linking against it anyway.\n");
                    Frontend.holdEarly(early, w, false);
                    continue;
                    }
                // A wasm LIBRARY's symbols resolve as imports in that
                // library's own package — `libX.wasm` is package "X" — so the
                // loader can wire each call to that module's exports. Stamped
                // on every reconstructed declaration; it rides into the IR as
                // the `pkg_<X>` attribute the wasm back end reads. Without it
                // the app imported `env.__addr_Greeter$vtbl`, which no host
                // supplies, and would not instantiate.
                String* pkgStem = (String*)0;
                if (mp.hasSuffix(String.withCString(".wasm")))
                    {
                    String* fn = mp.lastPathComponent();
                    if (fn.hasPrefix(String.withCString("lib")))
                        pkgStem = fn.substringBytes((u32)3,
                                                    fn.byteLength() - (u32)3 - (u32)5);
                    }
                if (pkgStem != (String*)0)
                    im.setPkg(pkgStem);
                for (u32 j = (u32)0; j < im.decls().count(); j = j + (u32)1)
                    {
                    Node* d = (Node*)im.decls().get(j);
                    if (pkgStem != (String*)0)
                        d.setPkg(pkgStem);
                    u16 k = d.kind();
                    if (k == (u16)nkClassDecl || k == (u16)nkProtocolDecl || k == (u16)nkEnumDecl || k == (u16)nkTypedefDecl)
                        parser.addTypeName(d.name());
                    // The operators of their own shape (`:operator(self ** o)`)
                    // an imported class or protocol defines, so the parse reads
                    // them as it reads the unit's own.
                    if (k == (u16)nkClassDecl || k == (u16)nkProtocolDecl)
                        parser.addImportedOperatorShapes(d);
                    if (k == (u16)nkTypedefDecl)
                        parser.addTypedef(d.name(), d.op());
                    if (k == (u16)nkStructDecl)
                        {
                        parser.addTypeName(d.name());
                        parser.addStructName(d.name());
                        }
                    }
                if (im.text() != (String*)0)
                    {
                    Array* tn = Frontend.tensorNamesInText(im.text());
                    for (u32 j = (u32)0; j < tn.count(); j = j + (u32)1)
                        {
                        String* nm = (String*)tn.get(j);
                        bool have = false;
                        for (u32 q = (u32)0; q < ifaceTensors.count(); q = q + (u32)1)
                            if (((String*)ifaceTensors.get(q)).equals(nm)) have = true;
                        if (!have) ifaceTensors.add((Object*)nm);
                        }
                    }
                // The block signatures its types name (#1622), for the parse
                // to make their base classes.
                for (u32 j = (u32)0; j < im.blocks().count(); j = j + (u32)1)
                    parser.addImportedBlockBase((Node*)im.blocks().get(j));
                // An xc library's own-index writers, by name, for the parse's
                // lifting (#1774); every other imported function is none.
                bool ownLib = pureTarget && im.abi() != (String*)0 && !mp.hasSuffix(String.withCString(".xtc.iface"));
                for (u32 j = (u32)0; j < im.decls().count(); j = j + (u32)1)
                    {
                    Node* fd = (Node*)im.decls().get(j);
                    if (fd.kind() == (u16)nkFunctionDecl)
                        {
                        parser.addImportedBlockFnRet(fd.name(), fd.op());
                        parser.addOwnIndex(fd.name(), ownLib ? (Array*)im.ownIdxNamed().get((Hashable*)fd.name()) : (Array*)0);
                        if (ownLib && im.summarisedNamed(fd.name()))
                            parser.addImportedFnRet(fd.name(), fd.op());
                        }
                    }
                importedIfaces.add((Object*)im);
                adoptedSlots.add((Object*)im);
                }
            }
        parser.setTensorReady(o.tensorImport());
        parser.setImportedTensorNames(ifaceTensors);
        parser.setTensorKernels(o.tensorKernels());
        parser.setTensorRegions(o.tensorRegions());

        parser.setParRuntimeHidden(IfaceImport.hidesFile(String.withCString("Par.xc")));
        Node* program = parser.parse();
        // The parse found it needs something more (the par runtime, the matmul
        // kernels, TensorStorage.xc, Memory.xc): start again with it.
        if (wantsAnotherPass(parser, program, o))
            return Frontend.lowerUnit(o);
        // --emit-ast: this parse, as libXcParser presents it, of the
        // declarations from the root file, as JSON; then stop. The parser is
        // the compile's own (with the types, typedefs and operators of every
        // linked library), so the tree is the one a compile would see.
        if (o.emitAst())
            {
            Array* dt = new Array();
            dt.addAll(parser.errors());
            dt.addAll(parser.warnings());
            XcParse* xp = XcParse._from((Object*)program, dt);
            String* js = xp.json(o.input());
            String* out = o.output();
            if (out != (String*)0 && !out.equals(String.withCString("-")))
                {
                if (!Files.writeText(out, js))
                    {
                    Stdio.printf("xcc: error: cannot write '%s'\n", out.cString());
                    driverExit((i32)1);
                    return (IRModule*)0;
                    }
                }
            else
                Stdio.printf("%s", js.cString());
            driverExit(xp.ok() ? (i32)0 : (i32)1);
            return (IRModule*)0;
            }
        // A PARSE ERROR MUST FAIL THE BUILD. The parser collected these all
        // along and nothing ever read them, so the shipped compiler took
        // `i32 x = ;`, said nothing, exited 0 and wrote a runnable binary —
        // while the reference refused it. Diagnostics the user never sees are
        // worse than no diagnostics: the build looks clean.
        // Parser WARNINGS, before the errors: each is "<category>\t<text>",
        // and a category named by `-Wno-<category>` is dropped here. Printed
        // even when the parse then fails, because a warning about the thing
        // that confused the parser is exactly what the reader needs.
        for (u32 w = (u32)0; w < parser.warnings().count(); w = w + (u32)1)
            {
            String* raw = (String*)parser.warnings().get(w);
            u32 tab = (u32)0;
            while (tab < raw.byteLength() && raw.byteAt(tab) != (u8)9)
                tab = tab + (u32)1;
            String* cat = raw.substringBytes((u32)0, tab);
            if (o.warningSuppressed(cat))
                continue;
            // With its source line and a caret under the column, as an
            // error is and as the reference prints every warning (#336).
            Frontend.holdEarly(early, raw.substringBytes(tab + (u32)1,
                                                         raw.byteLength() - tab - (u32)1), true);
            }
        if (parser.errors().count() > (u32)0)
            {
            Frontend.printAutoTrace(parser);
            Frontend.flushEarly(early);
            // Each message carries its own `file:line:col: error:` now (#78);
            // printDiagnostic adds the source line and the caret under it.
            for (u32 e = (u32)0; e < parser.errors().count(); e = e + (u32)1)
                Frontend.printDiagnostic((String*)parser.errors().get(e));
            // Status 1, as the reference: 3 is "unsupported", which the
            // differentials skip, and a program refused is not that.
            driverExit((i32)1);
            return (IRModule*)0;
            }
        u32 at = (u32)0;
        Map* importedFrom = new Map();   // class name -> the library that declared it (#1697)
            {
            for (u32 i = (u32)0; i < importedIfaces.count(); i = i + (u32)1)
                {
                IfaceImport* im = (IfaceImport*)importedIfaces.get(i);
                for (u32 j = (u32)0; j < im.decls().count(); j = j + (u32)1)
                    {
                    Node* d = (Node*)im.decls().get(j);
                    // A library's public global (#1635) the unit declares
                    // itself: its own `extern` with the library's type is
                    // that declaration again, and stands for it; another type,
                    // or a definition, is a second variable of the library's
                    // name.
                    if (d.kind() == (u16)nkVariableDecl && d.hasFlag((u32)NF_EXTERNAL)
                        && Frontend.ownGlobalMeets(program, d, im.source()))
                        continue;
                    program.insertKid(at, d);
                    at = at + (u32)1;
                    // …and which library declared each class, which a
                    // redefinition of it names (#1697).
                    if (d.kind() == (u16)nkClassDecl && im.source() != (String*)0
                        && importedFrom.get((Hashable*)d.name()) == (Object*)0)
                        importedFrom.set((Hashable*)d.name(), (Object*)im.source());
                    }
                }
            }
        // A program's own `extern` of a global a wasm library defines resolves
        // in that library's package, as its functions do: without it the
        // program imported `env.__addr_<name>`, which no host supplies (#648).
        for (u32 i = (u32)0; i < importedIfaces.count(); i = i + (u32)1)
            {
            IfaceImport* im = (IfaceImport*)importedIfaces.get(i);
            if (im.pkg() == (String*)0 || im.globals().count() == (u32)0)
                continue;
            for (u32 j = (u32)0; j < program.kidCount(); j = j + (u32)1)
                {
                Node* d = program.kid(j);
                if (d.kind() == (u16)nkVariableDecl && d.hasFlag((u32)NF_EXTERN) && d.kidCount() == (u32)0
                    && im.globals().contains((Hashable*)d.name()))
                    d.setPkg(im.pkg());
                }
            }

        // --emit-python (#774): a C-ABI shim for each exported function that
        // throws, so Python gets a status and a message. Before sema, so the
        // shims are analysed and exported like the program's own.
        if (o.emitPython())
            injectPythonShims(program, o);

        // #9 conformance downcast: on a backend that carries the conformance
        // itable, the `(P@ ?)obj` cast lowers to a call to a runtime helper that
        // walks obj → vtable → itable looking for the protocol's id. The driver
        // injects it as SOURCE — pure xtc, so the pointer-array stride is right on
        // every backend — before sema, so it is analysed like anything else.
        // Dead-function elimination drops it when no downcast uses it.
        // uxkit/026: a class with an `outlet` field or an `:action` method
        // auto-conforms to the binding protocol and has its setOutlet /
        // wireAction bodies written for it. BEFORE sema, so the synthesised
        // methods are what conformance checking sees.
        Array* designErrors = synthesizeDesignable(program);
        if (designErrors.count() > (u32)0)
            {
            Frontend.flushEarly(early);
            for (u32 e = (u32)0; e < designErrors.count(); e = e + (u32)1)
                Stdio.printf("%s", ((String*)designErrors.get(e)).cString());
            driverExit((i32)1);
            return (IRModule*)0;
            }
        if (carriesItable(o))
            injectConformanceHelper(program);
        // Runtime class names (className / newInstanceOfClass): the
        // per-module tables, before sema like the helpers above. True when a
        // call to either method would change them (see after sema).
        bool namesSwitch = injectClassNames(program, o, importedIfaces, xtcImports - foundationImports);
        // The class-layout check between a library and its clients (#1572).
        if (!injectClassAbi(program, o, abiLibs, abiIds))
            {
            driverExit((i32)1);
            return (IRModule*)0;
            }
        // …and of each library global the unit names (#1635).
        injectGlobalAbi(program, o, importedIfaces, tokens);
        // The C interface the driver reads out of libc's DWARF. The port has no
        // DWARF reader, so the same declarations come from a bundled stub — and
        // everything in it is marked C-ABI here, because that is a property of
        // where it came from and not something the source can say.
        injectCInterface(program, o, tokens, pp.preludeFiles(), at);

        Sema* sema = Sema.make();
        sema.setImportedFrom(importedFrom);
        // A use of a class only `class X;` declares is refused (#1755).
        sema.setForwardClasses(parser.forwardClasses(), pp.forwardFiles(parser.forwardClasses()));
        // §4.2 chain slots exist only where the vtable carries the chain word.
        sema.setChainCapable(carriesItable(o));
        // The target's pointer width, for the ptrdiff type of `p - q`. The same
        // pointerWidthOf() the lowering is handed below, so the two halves
        // cannot disagree about the address space they are compiling for.
        sema.setPointerWidth(pointerWidthOf(o));
        // `&arr[i]` on an array of instances needs the class-array arena
        // (#636 3b): arm64, and x86-64 with glibc (the dynamic default). Not
        // under -fbounds-check yet.
        sema.setClassArrayPointers(classArrayPointersOf(o));
        sema.setCountWidth(countWidthOf(o));
        // A LIBRARY build numbers every instance method a slot, because the
        // overrides live in a client that does not exist yet. The interface
        // this build emits publishes that numbering, so the decision has to be
        // made BEFORE the slots are assigned, not when they are written out.
        sema.vtable().setLibraryBuild(o.libraryBuild());
        sema.setMigrateBase(migrateBaseOf(o.migrate()));
        // arm64 and arm9 pass variadic arguments by the C ABI; every other
        // target shares one pack buffer, which sema guards (bug 273).
        sema.setCPackCarrier(layoutRow(o).cPackCarrier());
        sema.setCloakedTransitiveWarns(o.warningSuppressed(String.withCString("cloaked-transitive")));
        // Adopt each imported module's vtable numbering — its vtables are emitted,
        // so its slots are authoritative and local numbering continues above them.
        // Protocol numbering is NOT adopted in itable mode (every live multi-module
        // target): dispatch never goes through it, and adopting it is what created
        // the two-library collision the itable exists to end.
        // arm9 is the one target that dispatches a protocol through the ITABLE,
        // so its numbering is never read across a module boundary and adopting
        // it is what would make two independent libraries collide. Everywhere
        // else a `Proto*` receiver is called at a VTABLE slot, and that number
        // belongs to the library that emitted the tables — a client that
        // renumbered dispatched into a slot nothing filled, which is a null
        // function at run time rather than an error at build time.
        // arm9 AND x86_64 (bug 201): both link as several independently compiled
        // modules, where a program-global protocol slot number is unachievable —
        // dispatch goes through the itable and protocol numbering is not adopted.
        // Bug 266: the same holds for EVERY module that meets another one — see
        // itableDispatchOf.
        bool itableProtos = itableDispatchOf(o, xtcImports > (u32)0);
        // AMBIENT slots: the numbers a library assumed for the prelude classes.
        // Under shared-everything wasm the app and the library each emit their
        // own `String$vtbl`, and an object created by one is dispatched on by
        // the other — so the two layouts have to agree, and the library's is
        // the one already fixed (bug 091). Every other target has the same
        // problem one step removed: a client class that derives from Object
        // is laid out by the client, and a library's `a.equals(b)` on an
        // `Object*` reads the library's slot for Object.equals out of it (bug
        // 266). A library numbers the prelude per class, from each class's
        // ancestry alone, so two libraries agree and a client program adopts
        // the numbers. A library build numbers them the same way itself and
        // does not need to.
        bool adoptAmbient = layoutRow(o).cpu().equals(String.withCString("wasm32")) || (itableProtos && !o.libraryBuild());
        Map* ambientSeen = new Map();
        for (u32 i = (u32)0; i < adoptedSlots.count(); i = i + (u32)1)
            {
            IfaceImport* im = (IfaceImport*)adoptedSlots.get(i);
            Array* labels = im.methodSlots().allKeys();
            for (u32 j = (u32)0; j < labels.count(); j = j + (u32)1)
                {
                String* l = (String*)labels.get(j);
                sema.vtable().adopt(l,
                                    ((Number*)im.methodSlots().get((Hashable*)l)).asU32());
                }
            if (adoptAmbient)
                {
                Array* al = im.ambientSlots().allKeys();
                for (u32 j = (u32)0; j < al.count(); j = j + (u32)1)
                    {
                    String* l = (String*)al.get(j);
                    u32 slot = ((Number*)im.ambientSlots().get((Hashable*)l)).asU32();
                    // Two libraries that assumed DIFFERENT layouts for the same
                    // ambient class cannot both be satisfied, and picking one
                    // silently is the runtime trap 091 already is — one of them
                    // would dispatch into a slot the object does not have. Say
                    // so at build time instead.
                    Object* prev = ambientSeen.get((Hashable*)l);
                    if (prev != (Object*)0 && ((Number*)prev).asU32() != slot)
                        {
                        Frontend.flushEarly(early);
                        Stdio.printf("xc-fe: error: imported libraries disagree "
                                     "about the vtable slot of '%s' (%lu vs %lu); "
                                     "they were built against different ambient "
                                     "layouts and cannot be linked together\n",
                                     l.cString(),
                                     (u32)((Number*)prev).asU32(), (u32)slot);
                        driverExit((i32)1);
                        return (IRModule*)0;
                        }
                    ambientSeen.set((Hashable*)l, (Object*)Number.withU32(slot));
                    sema.vtable().adopt(l, slot);
                    }
                }
            if (itableProtos)
                continue;
            Array* pns = im.protoSlots().allKeys();
            for (u32 j = (u32)0; j < pns.count(); j = j + (u32)1)
                {
                String* pn = (String*)pns.get(j);
                Map* inner = (Map*)im.protoSlots().get((Hashable*)pn);
                if (inner == (Map*)0)
                    continue;
                Array* mns = inner.allKeys();
                for (u32 k = (u32)0; k < mns.count(); k = k + (u32)1)
                    {
                    String* mn = (String*)mns.get(k);
                    sema.vtable().adoptProtoSlot(pn, mn,
                                                 ((Number*)inner.get((Hashable*)mn)).asU32());
                    }
                }
            }
        sema.setTensorKernelsGiven(o.tensorKernels());
        // A tensor temporary fused into its reader, when optimising. As the reference.
        sema.setTensorFuse(o.tensorFuse());
        // A Python module's extern definitions may take and return tensors:
        // its shims pass them as DLPack (#774).
        sema.setPythonModule(o.emitPython());
        sema.analyse(program);
        // The class-name table and HAS_ATFMT are decided by the program: sema
        // saw a call resolve to Object.className() or
        // Object.newInstanceOfClass(), or a format holding `%@`. This pass was
        // built without them, so start again with them; the first pass's
        // diagnostics are dropped with it.
        // …or, with the standard library from libRuntimeSupport (#566), when
        // the program imports Coder.xc: the library's Coder makes the
        // program's classes by name, as the program's own copy would.
        bool libCoder = o.foundationLib() && pp.requestedProvided() != (Set*)0
                        && pp.requestedProvided().contains((Hashable*)String.withCString("Coder.xc"));
        bool wantNames = namesSwitch && (sema.usesClassNames() || libCoder) && !o.classNames();
        bool wantAt = sema.usesAtFormat() && !o.atFormat();
        // A small float's operations call FloatPack's routines (and
        // FloatPackKinds' for a pack that is not ieee): imported at the end of
        // the entry file when sema finds one, so a program with none is
        // unchanged.
        u32 wantPack = sema.packRoutines() & ~o.packRoutines();
        // Tensor expressions: sema read each as a tree; the parse writes their
        // kernels in the next pass.
        Array* wantKernels = Sema.tensorKernelsJoin(o.tensorKernels(), sema.tensorKernelRequests());
        // The ST's class-array arena (#636): a program that takes `&arr[i]` of
        // a heap array of instances imports ClassArena.xc, so one without is
        // unchanged.
        bool wantArena = isAtariRow(o) && sema.takesClassElemAddr() && !o.classArenaImport();
        if (wantNames || wantAt || wantPack != 0 || wantKernels != (Array*)0 || wantArena)
            {
            if (wantArena)
                o.setClassArenaImport(true);
            if (wantNames)
                o.setClassNames(true);
            if (wantAt)
                o.setAtFormat(true);
            o.setPackRoutines(o.packRoutines() | wantPack);
            if (wantKernels != (Array*)0)
                {
                o.setTensorKernels(wantKernels);
                // The statements to write as regions in the next parse
                // (#2116). As the reference.
                o.setTensorRegions(sema.tensorRegionRequests());
                // A tensor's matrix product is a grid block the GPU runtimes
                // run as their tiles: PAR_MATMUL now, not after another
                // parse. As the reference.
                for (u32 q = (u32)0; q < wantKernels.count(); q = q + (u32)1)
                    if (((String*)wantKernels.get(q)).hasPrefix(String.withCString("mm:")))
                        o.setParMatmul(true);
                }
            return Frontend.lowerUnit(o);
            }
        // The pass after a demotion (#1709) prints no warning or trace line:
        // the pass before it printed them, for the same source.
        bool quiet = o.parAutoDemoted();
        if (!quiet)
            Frontend.printAutoTrace(parser);
        if (quiet)
            early.removeAll();
        Frontend.flushEarly(early);
        // SEMA warnings — same shape and same suppression as the parser's
        // ("<category>\t<text>"), and printed BEFORE the error check so a
        // warning about the code that then failed still reaches the reader.
        for (u32 w = (u32)0; !quiet && w < sema.warnings().count(); w = w + (u32)1)
            {
            String* raw = (String*)sema.warnings().get(w);
            u32 tab = (u32)0;
            while (tab < raw.byteLength() && raw.byteAt(tab) != (u8)9)
                tab = tab + (u32)1;
            String* cat = raw.substringBytes((u32)0, tab);
            if (o.warningSuppressed(cat))
                continue;
            Frontend.printDiagnostic(raw.substringBytes(tab + (u32)1,
                                                        raw.byteLength() - tab - (u32)1));
            }
        // Same for SEMANTIC errors, and for the same reason.
        if (sema.errors().count() > (u32)0)
            {
            // The message carries its own `file:line:col: error:` when the node
            // it came from had a position, and a bare `error:` when it did not.
            for (u32 e = (u32)0; e < sema.errors().count(); e = e + (u32)1)
                Frontend.printDiagnostic((String*)sema.errors().get(e));
            driverExit((i32)1);
            return (IRModule*)0;
            }

        // -Wanalyze: the static analyser, after sema so it sees resolved types
        // and before lowering so it sees the code as WRITTEN — the optimiser
        // deletes a dead store itself, which would hide exactly what the check
        // is for. A warning changes neither the emitted code nor the exit
        // status (private:docs/Design/static-analysis.md §1).
        //
        // On STDERR, through Stdio.error — because `--dump-ast` and friends
        // write their artefact to stdout and the differentials compare it byte
        // for byte, so a warning landing in the middle of one would read as a
        // divergence in whichever file happened to warn.
        if (o.analyze() && !quiet)
            {
            Analyze* an = new Analyze();
            an.run(program);
            for (u32 i = (u32)0; i < an.diagnostics().count(); i = i + (u32)1)
                {
                String* line = String.withString((String*)an.diagnostics().get(i));
                line.appendByte((u8)'\n');
                Stdio.error(line);
                }
            }

        // The module INTERFACE, taken AFTER sema so the declarations carry the
        // types sema resolved. A library build embeds this; an executable
        // never asks for it, so it costs nothing to compute here and hand back.
        // The prelude's files are the AMBIENT surface: every unit already has
        // them, so this module does not export them as its own.
        // The standard library's state across a library boundary (see
        // stdStateHashOf): bound to the first imported library built from the
        // same sources, exported by a library build.
        Array* sdirs = pp.stdlibDirs();
        Set* boundFiles = new Set();
        String* boundPkg = (String*)0;   // wasm32: the library's package (`libX.wasm` -> X)
        String* boundLib = (String*)0;   // the library it bound to, by file name
        String* boundPath = (String*)0;  // …and its path
        Set* boundNames = new Set();     // …and the standard-library files it bound, by name
        Map* bindBodies = new Map();     // …of which, built from other sources, its copy's classes too, by name (#1762)
        String* bindPkg = (String*)0;    // wasm32: their package
        for (u32 li = (u32)0; li < xtcLibs.count(); li = li + (u32)1)
            {
            String* lp = (String*)xtcLibs.get(li);
            String* theirs = IfaceImport.stdStateOf(lp);
            if (theirs == (String*)0)
                continue;
            // `@<file>`: that library's state is another's (importsWithState-
            // Owners put the owner ahead of it, so it binds there).
            if (theirs.hasPrefix(String.withCString("@")))
                continue;
            Array* imps = IfaceImport.stdImportsOf(lp);
            Array* names = new Array();
            for (u32 k = (u32)0; k < pp.preludeNames().count(); k = k + (u32)1)
                names.add(pp.preludeNames().get(k));
            for (u32 k = (u32)0; k < imps.count(); k = k + (u32)1)
                names.add(imps.get(k));
            // Built from other sources than this compiler's, the program's
            // copies of the differing files would disagree with the library's
            // over the one state: each is bound to the library's copy where
            // their classes agree, and refused where they do not (#1762).
            if (!stdStateHashOf(names, sdirs).equals(theirs))
                {
                Array* take = new Array();
                String* why = stdBindOrRefuse(lp, names, sdirs, program, bindBodies, take, o);
                if (why != (String*)0)
                    {
                    Stdio.error(why);
                    driverExit((i32)1);
                    return (IRModule*)0;
                    }
                // Files whose declarations differ from the library's copy:
                // again, each taken from the library as a provided file is.
                if (take.count() > (u32)0)
                    return Frontend.takeStdAndRestart(o, lp, take);
                if (lp.hasSuffix(String.withCString(".wasm")) && lp.lastPathComponent().hasPrefix(String.withCString("lib")))
                    bindPkg = lp.lastPathComponent().substringBytes((u32)3, lp.lastPathComponent().byteLength() - (u32)8);
                }
            Array* pf = pp.preludeFiles().allObjects();
            for (u32 k = (u32)0; k < pf.count(); k = k + (u32)1)
                boundFiles.add((Hashable*)pf.get(k));
            for (u32 k = (u32)0; k < imps.count(); k = k + (u32)1)
                {
                Array* sp = pp.allSpellingsOf((String*)imps.get(k));
                for (u32 j = (u32)0; j < sp.count(); j = j + (u32)1)
                    boundFiles.add((Hashable*)sp.get(j));
                }
            for (u32 k = (u32)0; k < names.count(); k = k + (u32)1)
                boundNames.add((Hashable*)names.get(k));
            if (lp.hasSuffix(String.withCString(".wasm")))
                {
                String* fn = lp.lastPathComponent();
                if (fn.hasPrefix(String.withCString("lib")))
                    boundPkg = fn.substringBytes((u32)3, fn.byteLength() - (u32)3 - (u32)5);
                }
            boundLib = lp.lastPathComponent();
            boundPath = lp;
            break;
            }
        // A plugin host or a plugin bound to libRuntime binds, too, each of the
        // files libRuntime carries for them that it compiles (#1853), where
        // the file hashes as libRuntime's copy does; one that differs stays its
        // own, never bound to a layout it was not built with.
        if (boundPath != (String*)0 && Frontend.pluginUnit(o, pp))
            {
            Array* ps = IfaceImport.pluginSharedOf(boundPath);
            JsonVal* th = ps.count() > (u32)0 ? IfaceImport.stdHashesOf(boundPath) : (JsonVal*)0;
            for (u32 k = (u32)0; th != (JsonVal*)0 && k < ps.count(); k = k + (u32)1)
                {
                String* nm = (String*)ps.get(k);
                Array* sp = pp.allSpellingsOf(nm);
                if (sp.count() == (u32)0)
                    continue;
                JsonVal* h = th.member(nm.cString());
                Array* one = new Array();
                one.add((Object*)nm);
                if (h == (JsonVal*)0 || h.asStr() == (String*)0 || !h.asStr().equals(stdStateHashOf(one, sdirs)))
                    continue;
                for (u32 j = (u32)0; j < sp.count(); j = j + (u32)1)
                    boundFiles.add((Hashable*)sp.get(j));
                boundNames.add((Hashable*)nm);
                }
            }
        // A library whose base state is the bound library's (`@<owner>:<hash>`)
        // has state of its own besides: the standard-library files it was built
        // with beyond its owner's, which it exports. Bound to it as well, when
        // the client's copies of them hash the same (#1649): they were
        // compiled again here, so a library posted to its NotificationCenter
        // while the program's observers sat in another.
        Map* boundPkgOf = new Map();     // wasm32: such a library's state, by name, to its package
        for (u32 li = (u32)0; boundLib != (String*)0 && li < xtcLibs.count(); li = li + (u32)1)
            {
            String* lp = (String*)xtcLibs.get(li);
            String* theirs = IfaceImport.stdStateOf(lp);
            if (theirs == (String*)0 || !theirs.hasPrefix(String.withCString("@")))
                continue;
            u32 colon = theirs.byteLength();
            while (colon > (u32)0 && theirs.byteAt(colon - (u32)1) != (u8)':')
                colon = colon - (u32)1;
            if (colon == (u32)0 || !theirs.substringBytes((u32)1, colon - (u32)2).equals(boundLib))
                continue;
            Array* own = stdOwnNames(IfaceImport.stdImportsOf(lp), boundNames);
            if (own.count() == (u32)0)
                continue;
            if (!stdStateHashOf(own, sdirs).equals(theirs.substringFromByte(colon)))
                {
                Array* take = new Array();
                String* why = stdBindOrRefuse(lp, own, sdirs, program, bindBodies, take, o);
                if (why != (String*)0)
                    {
                    Stdio.error(why);
                    driverExit((i32)1);
                    return (IRModule*)0;
                    }
                if (take.count() > (u32)0)
                    return Frontend.takeStdAndRestart(o, lp, take);
                if (lp.hasSuffix(String.withCString(".wasm")) && lp.lastPathComponent().hasPrefix(String.withCString("lib")))
                    bindPkg = lp.lastPathComponent().substringBytes((u32)3, lp.lastPathComponent().byteLength() - (u32)8);
                }
            Set* ownFiles = new Set();
            for (u32 k = (u32)0; k < own.count(); k = k + (u32)1)
                {
                Array* sp = pp.spellingsOf((String*)own.get(k));
                for (u32 j = (u32)0; j < sp.count(); j = j + (u32)1)
                    {
                    boundFiles.add((Hashable*)sp.get(j));
                    ownFiles.add((Hashable*)sp.get(j));
                    }
                }
            if (lp.hasSuffix(String.withCString(".wasm")))
                {
                String* fn = lp.lastPathComponent();
                if (fn.hasPrefix(String.withCString("lib")))
                    {
                    String* pkg = fn.substringBytes((u32)3, fn.byteLength() - (u32)3 - (u32)5);
                    Array* sn = stdStateNames(program, ownFiles).allObjects();
                    for (u32 k = (u32)0; k < sn.count(); k = k + (u32)1)
                        boundPkgOf.set((Hashable*)sn.get(k), (Object*)pkg);
                    }
                }
            }
        // Another library built independently, with standard-library state
        // of its own, keeps its own copy of the files it carries: a file both
        // carry is two copies in the process (#1696). Where they disagree in
        // more than bodies, refused, naming the difference.
        for (u32 li = (u32)0; boundPath != (String*)0 && li < xtcLibs.count(); li = li + (u32)1)
            {
            String* lp = (String*)xtcLibs.get(li);
            String* theirs = IfaceImport.stdStateOf(lp);
            if (theirs == (String*)0 || theirs.hasPrefix(String.withCString("@")) || lp.equals(boundPath))
                continue;
            String* why = stdLibsRefusal(boundPath, lp);
            if (why != (String*)0)
                {
                Stdio.error(why);
                driverExit((i32)1);
                return (IRModule*)0;
                }
            }
        Set* stdBound = stdStateNames(program, boundFiles);
        // …and the error in flight (#1438): a throw in the library sets it,
        // and the client's call tests it after the call.
        if (boundFiles.count() > (u32)0)
            stdBound.add((Hashable*)String.withCString("__xtc_inflight_err"));
        Set* stdExport = new Set();
        // The standard-library files this library compiles as its own copies
        // (the prelude, the kept-as-source ones): their classes go in the
        // interface's `bindable`, so a client built from other sources can bind
        // the library's bodies where their declarations agree (#1762).
        Set* bindFiles = (Set*)0;
        String* stdState = (String*)0;
        Map* stdHashes = (Map*)0;        // …and each of those files' hash, by name
        Array* sharedNames = new Array(); // libRuntime: its files for plugin hosts and their plugins (#1853)
        String* sharedState = (String*)0; // …and their hash
        if (o.emitLib())
            {
            Array* names = new Array();
            for (u32 k = (u32)0; k < pp.preludeNames().count(); k = k + (u32)1)
                names.add(pp.preludeNames().get(k));
            Array* own = pp.stdImports();
            for (u32 k = (u32)0; k < own.count(); k = k + (u32)1)
                names.add(own.get(k));
            // A library that bound its state to another one has none of its
            // own: it names the owner (`@libA.dylib`), and a client of it alone
            // imports that library too and binds to it (importsWithState-
            // Owners). As the reference.
            if (boundFiles.count() == (u32)0)
                {
                stdState = stdStateHashOf(names, sdirs);
                stdHashes = stdFileHashes(names, sdirs);
                }
            else
                {
                stdState = String.withCString("@");
                if (boundLib != (String*)0)
                    stdState.append(boundLib);
                // …and, when it was built with standard-library files beyond
                // its owner's, a hash of those, which a client binds to it
                // (#1649).
                Array* mine = stdOwnNames(own, boundNames);
                if (boundLib != (String*)0 && mine.count() > (u32)0)
                    {
                    stdState.appendCString(":");
                    stdState.append(stdStateHashOf(mine, sdirs));
                    stdHashes = stdFileHashes(mine, sdirs);
                    }
                }
            Set* ownFiles = new Set();
            Array* pf = pp.preludeFiles().allObjects();
            for (u32 k = (u32)0; k < pf.count(); k = k + (u32)1)
                if (!boundFiles.contains((Hashable*)pf.get(k)))
                    ownFiles.add((Hashable*)pf.get(k));
            for (u32 k = (u32)0; k < own.count(); k = k + (u32)1)
                {
                Array* sp = pp.spellingsOf((String*)own.get(k));
                for (u32 j = (u32)0; j < sp.count(); j = j + (u32)1)
                    if (!boundFiles.contains((Hashable*)sp.get(j)))
                        ownFiles.add((Hashable*)sp.get(j));
                }
            // libRuntime's files for plugin hosts and their plugins (#1853):
            // hashed apart from its stdState, which its other clients match as
            // before, each one's hash in stdHashes, and their state exported
            // with the rest.
            if (o.runtimeMembers() != (Array*)0 && boundFiles.count() == (u32)0)
                {
                sharedNames = pp.sharedImports();
                if (sharedNames.count() > (u32)0)
                    {
                    sharedState = stdStateHashOf(sharedNames, sdirs);
                    Map* sh = stdFileHashes(sharedNames, sdirs);
                    Array* shk = sh.allKeys();
                    for (u32 k = (u32)0; stdHashes != (Map*)0 && k < shk.count(); k = k + (u32)1)
                        stdHashes.set((Hashable*)shk.get(k), sh.get((Hashable*)shk.get(k)));
                    for (u32 k = (u32)0; k < sharedNames.count(); k = k + (u32)1)
                        {
                        Array* sp = pp.spellingsOf((String*)sharedNames.get(k));
                        for (u32 j = (u32)0; j < sp.count(); j = j + (u32)1)
                            ownFiles.add((Hashable*)sp.get(j));
                        }
                    }
                }
            stdExport = stdStateNames(program, ownFiles);
            stdExport.add((Hashable*)String.withCString("__xtc_inflight_err"));
            bindFiles = ownFiles;
            // …and the state of the standard-library files it PROVIDES
            // (Deflate.xc, say): another library built on its own may provide
            // the same file, and the process should hold one copy of its class
            // tables, statics and singletons (#1696). Exported and shared as
            // the files above are, on the targets that share it so far.
            Array* pvp = Frontend.sharesLibStdState(o.targetRow()) ? pp.providedPaths() : new Array();
            Set* provFiles = new Set();
            for (u32 k = (u32)0; k < pvp.count(); k = k + (u32)1)
                if (!boundFiles.contains((Hashable*)pvp.get(k)))
                    provFiles.add((Hashable*)pvp.get(k));
            Array* ps = stdStateNames(program, provFiles).allObjects();
            for (u32 k = (u32)0; k < ps.count(); k = k + (u32)1)
                stdExport.add((Hashable*)ps.get(k));
            }
        // A plugin's plain build keeps its state to itself: exported, it would
        // be one weak definition among the host's and libRuntime's, and dyld
        // would bind the plugin's uses to theirs.
        if (o.privateStd())
            stdExport = new Set();
        // Where each definition came from, for the link's clash check (#663).
        if (o.emitIface())
            o.setOriginsText(Origins.table(program));

        Lower* lower = Lower.make();
        // The static-init guards shared with another image take the threaded
        // protocol (#1696).
        Set* shared = new Set();
        Array* sb = stdBound.allObjects();
        for (u32 k = (u32)0; k < sb.count(); k = k + (u32)1)
            shared.add((Hashable*)sb.get(k));
        Array* se = stdExport.allObjects();
        for (u32 k = (u32)0; k < se.count(); k = k + (u32)1)
            shared.add((Hashable*)se.get(k));
        if (Frontend.sharesStdState(o.targetRow()))
            lower.setSharedStatics(shared);
        // IR outlining (XC_PAR_PROPOSE=outline): the optimiser's blocks get
        // their kernels from this lowering's printers.
        // And for blocks fused once inlining makes them neighbours (#147),
        // which become blocks again in the optimiser.
        if (optOutline() || Platform.env(String.withCString("XC_PAR_PROPOSE")).equals(String.withCString("outline"))
            || !o.noParFuse())
            optSetParKernelHook((ParKernelHook*)LowerKernelHook.with(lower));
        lower.setPointerWidth(pointerWidthOf(o));
        lower.setCountWidth(countWidthOf(o));
        lower.setAlignCaps(fieldAlignCapOf(o), tailAlignCapOf(o));
        // A vtable's shape is the target's, not the language's: the backends that
        // link separate shared objects carry a parent link and a conformance
        // itable ahead of the methods, and the ones that do not keep the
        // parent-free vtable and decide conformance at compile time.
        lower.setVtableAncestry(carriesItable(o));
        // The 8-byte instance header and the vtable's dealloc word, where the
        // target row says its runtime has them (compact-object-header.md).
        lower.setForwardClasses(parser.forwardClasses());   // `class X;` (#1755)
        lower.setCompactObjects(o.targetRow() != (TargetRow*)0 && o.targetRow().compactObjects());
        // An element of an array of instances carries a tag where the
        // hardware ignores a pointer's top byte (#636 3b): arm64.
        // Element pointers carry bit 63 on Apple's arm64 rows only. Android
        // tags every heap pointer in its top byte (bit 63 set), and so does
        // arm64 Linux with memory tagging, so there the arena lies below 4 GB
        // and an element pointer is its plain address (the aapcs64 rows).
        lower.setTaggedElems(classArrayPointersOf(o) && o.targetRow().cpu().equals(String.withCString("arm64"))
                             && !o.targetRow().abi().equals(String.withCString("aapcs64")));
        // The Crypto framework's builtins call kernels the back end emits on
        // the arm64 rows (#1794); elsewhere caps is 0. As the reference.
        lower.setCryptoKernels(o.targetRow() != (TargetRow*)0 && o.targetRow().cpu().equals(String.withCString("arm64")));
        // On a row whose arena costs its retain and release (#636: arm9), a
        // unit takes the arena only where it may be pointed into: it takes
        // `&arr[i]`, or it is part of a bigger image (no main, -c, a library).
        // On the ST, whose programs are whole, exactly when ClassArena.xc is in.
        lower.setClassArrayPointers(classArrayPointersOf(o)
                                    && (isAtariRow(o) ? o.classArenaImport()
                                        // xt6502, whole too: its runtime is linked by reference.
                                        : isXt6502Row(o) ? sema.takesClassElemAddr()
                                        : (!arenaOnDemand(o) || sema.takesClassElemAddr() || !definesMainIn(program)
                                           || o.compileOnly() || o.emitLib())));
        lower.setVtableItable(carriesItable(o));
        // Where a program-global protocol slot cannot be handed out, dispatch
        // goes through the itable (bugs 201, 266).
        lower.setItableDispatch(itableProtos);
        lower.setNativeVarargs(layoutRow(o).nativeVarargs());                         // bug 179
        lower.setCPackCarrier(layoutRow(o).cPackCarrier());
        // The race-free static-init once (threading.md §9.5). -1 = decide per
        // module; -f[no-]thread-safe-arc forces it, because atomic ARC and this
        // once ride the same switch and a program that asks for one gets both.
        lower.setThreadSafeStatics(o.threadSafeArc());
        lower.setBoundsCheck(o.boundsCheck());
        lower.setCheckFreed(o.checkFreed());
        lower.setClosedWorld(o.closedWorld());
        lower.setPureImports(pureImports.count() > (u32)0 ? pureImports : (Map*)0, o.input());
        lower.setOwnIdxImports(ownIdxImports.count() > (u32)0 ? ownIdxImports : (Map*)0,
                               ownIdxImports.count() > (u32)0 ? ownIdxSums : (Map*)0);
        lower.setParFields(!o.warningSuppressed(String.withCString("par-fields")));
        // An executable of xc alone (the driver's word) that imports no
        // library but xcc's runtime: main tells the par runtime so (#15).
        lower.setPureProgram(o.pureProgram() && Frontend.onlyRuntimeLibs(o));
        // -g, as the reference's driver sets it up: a fresh file table, and the
        // program's own source registered first, so it is file 0 and names the
        // compile unit (imports are lowered first and would otherwise take it).
        // XC_PAR_PROPOSE=report or outline (IR Propose, experimental): the
        // source lines on the IR, as -g puts them there, but the locals left
        // to mem2reg, so the optimiser sees the loops a release build has (and
        // the outliner can tell the program's loops from the library's).
        String* ppMode = Platform.env(String.withCString("XC_PAR_PROPOSE"));
        bool ppLines = ppMode.equals(String.withCString("report")) || ppMode.equals(String.withCString("outline")) || optOutline();
        lower.setDebugInfo(o.debugInfo() || ppLines);
        lower.setDebugPinning(o.debugInfo());
        IRDbg.resetFiles();
        if (o.debugInfo() || ppLines)
            {
            IRDbg.setWorkingDirectory(Frontend.workingDirectory());
            IRDbg.fileIdForPath(IRDbg.canonicalPath(o.input()));
            }
        // -fpar-kernels=all: every form, whatever the target, so a worker on
        // another machine (xcd, ParRemote.xc) finds the one its GPU takes.
        bool allK = o.parKernelsAll();
        // --par-devices=cpu (#1995): no form at all, so every block is built
        // for the CPU's threads, and main locks the runtime to them.
        bool noK = o.parCpuOnly() || Frontend.cpuOnlyLib(o);
        // The row's kernel forms (the reference's driver says which).
        TargetRow* kr = o.targetRow();
        lower.setParMetal(!noK && (allK || (kr != (TargetRow*)0 && kr.hasParKernel("metal"))));
        lower.setParPTX(!noK && (allK || (kr != (TargetRow*)0 && kr.hasParKernel("ptx"))));
        lower.setParSPIRV(!noK && (allK || (kr != (TargetRow*)0 && kr.hasParKernel("spirv"))));
        lower.setParWGSL(!noK && (allK || (kr != (TargetRow*)0 && kr.hasParKernel("wgsl"))));
        lower.setParLockCpu(noK);
        // x86-64 and arm64 Linux, and Android (arm64 ELF, the same link), lay
        // a global over 4 GB after all other data; arm64 macOS and iOS reserve
        // it at start-up (#646).
        lower.setLargeData(kr != (TargetRow*)0
                           && (((kr.cpu().equals(String.withCString("x86_64")) || kr.cpu().equals(String.withCString("arm64")))
                                && kr.os().equals(String.withCString("linux")))
                               || (kr.cpu().equals(String.withCString("arm64"))
                                   && (kr.os().equals(String.withCString("android")) || kr.os().equals(String.withCString("macos"))
                                       || kr.os().equals(String.withCString("ios"))))));
        lower.setVtable(sema.vtable());
        if (bindBodies.count() > (u32)0)
            bindStdClasses(program, bindBodies, bindPkg);
        IRModule* mod = lower.run(program, moduleNameOf(o.input()));
        // --par-style=auto imported the runtime for loops par-check has now
        // demoted, every one: the unit needs no runtime. Its warnings are
        // printed, and it is parsed once more without Par.xc, so it is the
        // program --par-style=cpu builds: no runtime, no warm-up at start
        // (#1709).
        if (mod != (IRModule*)0 && o.parAutoImport() && !o.parAutoDemoted() && lower.parAllAutoDemoted()
            && lower.errors().count() == (u32)0 && !lower.failed())
            {
            Frontend.printLowerWarnings(o, lower);
            o.setParAutoImport(false);
            o.setParAutoDemoted(true);
            return Frontend.lowerUnit(o);
            }
        // A library exports its public globals (#1635), the ones its
        // interface records (IfaceWrite.publicGlobal, on the same files): a
        // zero-initialised one too, which is otherwise a common symbol no
        // export list names.
        // …and a unit reaches a library's public globals on win64 through
        // their import-table slots, as the library's bound standard-library
        // state (#1635): the program's own matching `extern` stands for one.
        // An object's (-c) interface is no DLL's (#1784): its globals and its
        // checks are linked with the program, so they have no import-table
        // slot and are reached directly.
        Set* libGlobals = new Set();
        Set* objNames = new Set();
        for (u32 k = (u32)0; k < importedIfaces.count(); k = k + (u32)1)
            {
            IfaceImport* gi = (IfaceImport*)importedIfaces.get(k);
            bool fromObj = gi.source() != (String*)0 && gi.source().hasSuffix(String.withCString(".xtc.iface"));
            Array* dg = gi.declaredGlobals().allObjects();
            for (u32 q = (u32)0; q < dg.count(); q = q + (u32)1)
                {
                String* g = (String*)dg.get(q);
                libGlobals.add((Hashable*)g);
                if (fromObj)
                    {
                    objNames.add((Hashable*)g);
                    objNames.add((Hashable*)IfaceImport.globalAbiSymbol(g, gi.globalType(g)));
                    }
                }
            Array* cs = gi.classStamps().allValues();
            for (u32 q = (u32)0; fromObj && q < cs.count(); q = q + (u32)1)
                objNames.add((Hashable*)cs.get(q));
            }
        Set* publicGlobals = new Set();
        if (o.emitIface())
            for (u32 k = (u32)0; k < program.kidCount(); k = k + (u32)1)
                if (IfaceWrite.publicGlobal(program.kid(k), pp.ambientFiles()))
                    publicGlobals.add((Hashable*)program.kid(k).name());
        if (mod != (IRModule*)0)
            {
            Array* syms = mod.syms();
            for (u32 k = (u32)0; k < syms.count(); k = k + (u32)1)
                {
                IRSymbol* sym = (IRSymbol*)syms.get(k);
                bool vtab = sym.kind() == (u8)SYM_VTABLE;
                if ((sym.kind() != (u8)SYM_DATAGLOBAL && !vtab) || sym.isTaskLocal())
                    continue;
                if (stdBound.contains((Hashable*)sym.name()))
                    {
                    sym.setAttr(String.withCString("extern"), true);
                    if (!vtab)
                        sym.setBytes((Array*)0);
                    // wasm32 reaches it through the library's __addr_ getter,
                    // imported from the library's package, as an imported
                    // class's vtable is.
                    String* symPkg = (String*)boundPkgOf.get((Hashable*)sym.name());
                    if (symPkg == (String*)0)
                        symPkg = boundPkg;
                    if (symPkg != (String*)0)
                        {
                        String* pk = String.withCString("pkg_");
                        pk.append(symPkg);
                        sym.setAttr(pk, true);
                        }
                    // win64 through its import-table slot: only this state,
                    // not every extern global (a C path's data defined in
                    // clang's object is linked, and has no slot).
                    if (o.target().equals(String.withCString("win64")))
                        sym.setAttr(String.withCString("dllimport"), true);
                    }
                else if (stdExport.contains((Hashable*)sym.name()))
                    {
                    sym.setAttr(String.withCString("exported"), true);
                    // Shared with every other library that carries it: a weak
                    // definition, used through the GOT, so the loader binds
                    // every image's uses to one copy (#1696).
                    if (Frontend.sharesLibStdState(kr))
                        sym.setAttr(String.withCString("interpose"), true);
                    }
                else if (o.emitLib() && !vtab && !sym.isExtern() && publicGlobals.contains((Hashable*)sym.name()))
                    sym.setAttr(String.withCString("exported"), true);
                else if (!vtab && sym.isExtern() && o.target().equals(String.withCString("win64"))
                         && !objNames.contains((Hashable*)sym.name())
                         && (libGlobals.contains((Hashable*)sym.name())
                             || sym.name().hasPrefix(String.withCString("__xcc_global_abi_"))
                             || sym.name().hasPrefix(String.withCString("__xcc_class_layout_"))))
                    sym.setAttr(String.withCString("dllimport"), true);
                }
            // Each public global's load-time check (#1635): a byte the
            // module exports under a name hashing the global's type as its
            // interface spells it, which a client that names the global
            // refers to (injectGlobalAbi). Added here, after sema has sized
            // an unsized array, so the spelling is the interface's. Every
            // module with an interface defines them, an object (-c) too, so
            // its clients' references resolve when the objects are linked.
            String* acpu = layoutRow(o).cpu();
            if (o.emitIface() && (acpu.equals(String.withCString("arm64")) || acpu.equals(String.withCString("x86_64"))
                                || acpu.equals(String.withCString("wasm32"))))
                {
                Set* stamped = new Set();
                for (u32 k = (u32)0; k < program.kidCount(); k = k + (u32)1)
                    {
                    Node* d = program.kid(k);
                    if (!IfaceWrite.publicGlobal(d, pp.ambientFiles()) || stamped.contains((Hashable*)d.name()))
                        continue;
                    stamped.add((Hashable*)d.name());
                    IRSymbol* st = IRSymbol.dataGlobal(IfaceImport.globalAbiSymbol(d.name(), IfaceWrite.ty(d)),
                                                       String.withCString("U8"));
                    Array* one = new Array();
                    one.add((Object*)Number.with((u32)1));
                    st.setBytes(one);
                    st.setAttr(String.withCString("exported"), true);
                    mod.addSym(st);
                    }
                }
            }
        // Instructions an optimisation pass makes later carry no location of
        // their own; they must not take the last statement's.
        IRDbg.clearCurrent();
        o.setCallSites(lower.callSites());
        // Lowering warnings, printed even when the lowering then fails.
        if (!quiet)
            Frontend.printLowerWarnings(o, lower);
        if (lower.errors().count() > (u32)0)
            {
            for (u32 e = (u32)0; e < lower.errors().count(); e = e + (u32)1)
                Frontend.printDiagnostic((String*)lower.errors().get(e));
            // As the reference's driver ends a failed lowering.
            Stdio.error(String.withCString("xcc: IR lowering failed\n"));
            driverExit((i32)1);
            return (IRModule*)0;
            }
        if (mod == 0 || lower.failed())
            {
            Stdio.printf("xc-fe: %s: unsupported: %s\n", o.input().cString(),
                         lower.why() == 0 ? "?" : lower.why().cString());
            driverExit((i32)3);
            return (IRModule*)0;
            }

        // The interface, after the lowering: whether a function returns its
        // class by value is decided there from the body (NF_BYVALUE), and a
        // client that sees no body takes it from here. As the reference.
        // A library's functions whose results depend on their arguments alone
        // (#1589): its interface says so, and it defines a marker for each.
        // Only where clients honour them (arm64 and x86-64, whose loaders
        // check the markers); a wasm32 library writes no summary.
        String* pureCpu = layoutRow(o).cpu();
        bool pureRow = pureCpu.equals(String.withCString("arm64")) || pureCpu.equals(String.withCString("x86_64"));
        IfaceWrite.setPure(o.emitIface() && o.emitLib() && o.abiId() != (String*)0 && pureRow ? lower.pureFns() : (Map*)0);
        // …and those that write through a pointer argument only at the
        // element an index argument names (#1774), on the same terms.
        IfaceWrite.setOwnIdx(o.emitIface() && o.emitLib() && o.abiId() != (String*)0 && pureRow ? lower.ownIdxFns() : (Map*)0);
        // libRuntimeSupport (#566): its provided files' C prototypes go into
        // the interface too, for the files a client compiles itself.
        Set* protoFiles = (Set*)0;
        if (o.emitIface() && o.runtimeMembers() != (Array*)0 && o.runtimeAllStd())
            {
            protoFiles = new Set();
            Array* pf = pp.providedFiles();
            for (u32 k = (u32)0; k < pf.count(); k = k + (u32)1)
                protoFiles.add((Hashable*)pf.get(k));
            }
        IfaceWrite.setProtoFiles(protoFiles);
        if (o.emitPython())
            writePythonModule(program, o);
        if (o.emitIface())
            {
            String* j = IfaceWrite.jsonWithState(program, sema.vtable(), pp.ambientFiles(), cImports,
                                                 o.classTable(), pp.stdImports(), stdState, stdHashes,
                                                 o.emitLib() ? pp.ownDefines() : (Array*)0);
            if (o.emitLib() && bindFiles != (Set*)0)
                {
                j = IfaceWrite.withBindable(j, program, bindFiles);
                // …and all each of those files declares, for a client whose
                // copy of one declares otherwise (#1762).
                Map* byName = new Map();
                Array* sp = bindFiles.allObjects();
                for (u32 k = (u32)0; k < sp.count(); k = k + (u32)1)
                    {
                    String* n = ((String*)sp.get(k)).lastPathComponent();
                    // Not one a program compiles from source: it is never taken.
                    if (Preprocessor.keepAsSource(n))
                        continue;
                    // …and only the standard library's files: not a C
                    // interface the unit read as source (arm9's
                    // selfhost-iface/c.xc, whose declarations stand for libc's).
                    if (pp.stdNameOf(Preprocessor.canonPath(Preprocessor.absPath((String*)sp.get(k)))) == (String*)0)
                        continue;
                    Set* one = (Set*)byName.get((Hashable*)n);
                    if (one == (Set*)0)
                        {
                        one = new Set();
                        byName.set((Hashable*)n, (Object*)one);
                        }
                    one.add((Hashable*)sp.get(k));
                    }
                Map* defs = new Map();
                Array* bn = byName.allKeys();
                for (u32 k = (u32)0; k < bn.count(); k = k + (u32)1)
                    defs.set((Hashable*)bn.get(k), (Object*)pp.definesIn((Set*)byName.get((Hashable*)bn.get(k))));
                j = IfaceWrite.withBindableDecls(j, program, sema.vtable(), cImports, byName, defs);
                }
            // libRuntime, and an xc library: the standard-library files it
            // provides.
            Array* pv = pp.providedFiles();
            if (o.runtimeMembers() == (Array*)0 && pv.count() > (u32)0)
                j = IfaceWrite.withProvides(j, pv);
            // …and which of its declarations those files made, which its
            // clients see only when they import the file or reach the
            // declaration through one they see (#1674).
            if (o.emitLib() && o.runtimeMembers() == (Array*)0 && (pv.count() > (u32)0 || o.privateDirs().count() > (u32)0))
                j = IfaceWrite.withStdDecls(j, stdDeclFiles(program, pp, true, o.privateDirs()));
            if (o.runtimeMembers() != (Array*)0)
                {
                // …and the root file itself, which no #import named.
                String* root = o.input() == (String*)0 ? (String*)0 : o.input().lastPathComponent();
                bool member = false, listed = false;
                for (u32 k = (u32)0; root != (String*)0 && k < o.runtimeMembers().count(); k = k + (u32)1)
                    if (((String*)o.runtimeMembers().get(k)).equals(root))
                        member = true;
                for (u32 k = (u32)0; member && k < pv.count(); k = k + (u32)1)
                    if (((String*)pv.get(k)).equals(root))
                        listed = true;
                if (member && !listed)
                    {
                    pv.add((Object*)root);
                    pv.sort();
                    }
                j = IfaceWrite.withProvides(j, pv);
                // libRuntimeSupport, which provides the whole standard library
                // (#566): which file made each declaration, so a program sees
                // those of the files it imports, as from source (#1674).
                if (o.runtimeAllStd())
                    j = IfaceWrite.withStdDecls(j, stdDeclFiles(program, pp, false, new Array()));
                // …and its files for plugin hosts and their plugins, with the
                // classes they declare, whose slots only such a unit adopts (#1853).
                if (sharedState != (String*)0)
                    j = IfaceWrite.withPluginShared(j, sharedNames, sharedState, sharedClasses(program, pp, parser.blkFirstFiles()));
                }
            // A library of xc alone says so (#15): its clients stay all xc.
            if (o.emitLib() && o.pureProgram() && Frontend.onlyRuntimeLibs(o))
                j = IfaceWrite.withPure(j);
            // …and one built CPU-only, so its clients lock too (#1995).
            if (o.emitLib() && o.parCpuOnly())
                j = IfaceWrite.withParCpu(j);
            if (o.abiId() != (String*)0)
                j = IfaceWrite.withAbi(j, o.abiId());
            o.setIfaceJson(j);
            Frontend.addClassLayoutStamps(mod, o, j);
            Array* pw = IfaceWrite.pureWritten();
            for (u32 k = (u32)0; pw != (Array*)0 && o.abiId() != (String*)0 && k < pw.count(); k = k + (u32)1)
                Frontend.addPureMarker(mod, Frontend.pureMarker(o.abiId(), (String*)pw.get(k)));
            Array* ow = IfaceWrite.ownIdxWritten();
            for (u32 k = (u32)0; ow != (Array*)0 && o.abiId() != (String*)0 && k < ow.count(); k = k + (u32)1)
                Frontend.addPureMarker(mod, Frontend.ownIdxMarker(o.abiId(), (String*)ow.get(k)));
            }

        // The tree is taken apart once the optimiser has run (releaseTree),
        // not here: the lowering's kernel printers, which the optimiser calls
        // for the blocks its outliner makes, still read it (#1989).
        _tree = program;
        return mod;
        }

    // Each exported class's layout check (#1784): a byte under the name
    // IfaceImport.classLayoutSymbols gives it from the interface `j`, which a
    // client that names the class refers to. Every module with an interface
    // defines them, an object (-c) too.
    static void addClassLayoutStamps(IRModule* mod, FeOptions* o, String* j)
        {
        String* lcpu = layoutRow(o).cpu();
        if (mod != (IRModule*)0
            && (lcpu.equals(String.withCString("arm64")) || lcpu.equals(String.withCString("x86_64"))
                || lcpu.equals(String.withCString("wasm32"))))
            {
            // libRuntime also defines those of the classes it carries, which a
            // C or C++ object compiled for libRuntimeSupport refers to (#1782).
            bool libRuntime = o.runtimeMembers() != (Array*)0 && !o.runtimeAllStd();
            JsonVal* root = JsonParser.parse(j);
            Map* stamps = libRuntime ? IfaceImport.runtimeLayoutSymbols(root) : IfaceImport.classLayoutSymbols(root);
            Array* cn = stamps.allKeys().sorted();
            for (u32 k = (u32)0; k < cn.count(); k = k + (u32)1)
                {
                IRSymbol* st = IRSymbol.dataGlobal((String*)stamps.get((Hashable*)cn.get(k)), String.withCString("U8"));
                Array* one = new Array();
                one.add((Object*)Number.with((u32)1));
                st.setBytes(one);
                st.setAttr(String.withCString("exported"), true);
                mod.addSym(st);
                }
            }
        }

    // The marker a library defines while its function or method `sym` is pure
    // (#1589), and a client that relied on it refers to.
    static String* pureMarker(String* abi, String* sym)
        {
        String* m = String.withCString("__xcc_pure_");
        m.append(abi);
        m.appendCString("_");
        m.append(sym);
        return m;
        }

    // The marker a library defines while its function or method `sym` is an
    // own-index writer with the pairs its interface gives (#1774), and a
    // client that relied on it refers to.
    static String* ownIdxMarker(String* abi, String* sym)
        {
        String* m = String.withCString("__xcc_ownidx_");
        m.append(abi);
        m.appendCString("_");
        m.append(sym);
        return m;
        }

    // `i32 <marker>(void) { return 1; }`, in the library's module.
    static void addPureMarker(IRModule* mod, String* name)
        {
        IRFunc* f = new IRFunc();
        f.setName(name);
        IRValue* mem = new IRValue(String.withCString("Mem"));
        f.addParam(mem);
        IRBlock* b = new IRBlock(String.withCString("bb_entry"));
        IRInsn* c = IRInsn.with(String.withCString("Const"));
        c.add(IROperand.immI((i64)1, String.withCString("I32")));
        IRValue* v = new IRValue(String.withCString("I32"));
        c.setRes(v);
        b.add(c);
        IRInsn* r = IRInsn.with(String.withCString("Return"));
        r.add(IROperand.useVal(v));
        r.add(IROperand.useVal(mem));
        b.setTerm(r);
        f.addBlock(b);
        mod.addFunc(f);
        mod.addSym(IRSymbol.func(name, String.withCString("() -> I32"), false, false));
        }

    // Print one diagnostic the way the reference's XTDiagnosticEngine does,
    // on STDERR: `file:line:col: error: message`, then the source line, then
    // a caret under the column — with the same three ANSI colours (bold
    // location, red level, green caret) and the same tab-to-four-spaces rule,
    // so the two compilers' output is the same bytes. A message with no
    // position (`error: …`) prints as it is.
    // The decimal value of a run of digits; anything else stops it. Line and
    // column numbers only — no sign, no overflow to speak of.
    static u32 digitsOf(String* s)
        {
        u32 v = (u32)0;
        for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
            {
            u32 ch = s.charAtByte(i);
            if (ch < (u32)48 || ch > (u32)57)
                return v;
            v = v * (u32)10 + (ch - (u32)48);
            }
        return v;
        }

    // A diagnostic held until the --par-style=auto restart is decided: 'D' and
    // the message for printDiagnostic, 'R' and the text for Stdio.error.
    static void holdEarly(Array* early, String* msg, bool diagnostic)
        {
        String* held = String.withCString(diagnostic ? "D" : "R");
        held.append(msg);
        early.add((Object*)held);
        }

    // Lowering warnings, "<category>\t<text>" as the parser's are.
    static void printLowerWarnings(FeOptions* o, Lower* lower)
        {
        for (u32 w = (u32)0; w < lower.warnings().count(); w = w + (u32)1)
            {
            String* raw = (String*)lower.warnings().get(w);
            u32 tab = (u32)0;
            while (tab < raw.byteLength() && raw.byteAt(tab) != (u8)9)
                tab = tab + (u32)1;
            if (o.warningSuppressed(raw.substringBytes((u32)0, tab)))
                continue;
            Frontend.printDiagnostic(raw.substringBytes(tab + (u32)1, raw.byteLength() - tab - (u32)1));
            }
        }

    static void flushEarly(Array* early)
        {
        for (u32 i = (u32)0; i < early.count(); i = i + (u32)1)
            {
            String* held = (String*)early.get(i);
            String* msg = held.substringFromByte((u32)1);
            if (held.byteAt((u32)0) == (u8)'D')
                Frontend.printDiagnostic(msg);
            else
                Stdio.error(Types.packSpelling(msg));
            }
        early.removeAll();
        }

    // Stdio.error writes exactly what it is given; a diagnostic is a line.
    static String* withNewline(String* s)
        {
        String* out = String.withString(s);
        out.appendByte((u8)10);
        return out;
        }

    static void printDiagnostic(String* msg)
        {
        // A small float's canonical type name as the source writes it.
        msg = Types.packSpelling(msg);
        // A name a library keeps to itself: say which file to import (#1674).
        msg = IfaceImport.withHint(msg);
        String* bold = String.withCString("\x1b[1m");
        String* red = String.withCString("\x1b[1;31m");
        String* green = String.withCString("\x1b[1;32m");
        String* reset = String.withCString("\x1b[0m");
        String* magenta = String.withCString("\x1b[1;35m");
        // "<loc>: error: <text>" or "<loc>: warning: <text>".
        string kind = "error:";
        String* colour = red;
        u32 skip = (u32)9;
        u32 ep = msg.byteIndexOf(String.withCString(": error: "));
        u32 wp = msg.byteIndexOf(String.withCString(": warning: "));
        if (wp != String.notFound() && (ep == String.notFound() || wp < ep))
            {
            ep = wp;
            kind = "warning:";
            colour = magenta;
            skip = (u32)11;
            }
        if (ep == String.notFound() || ep == (u32)0)
            {
            Stdio.error(Frontend.withNewline(msg));
            return;
            }
        String* loc = msg.substringBytes((u32)0, ep); // file:line:col
        String* text = msg.substringFromByte(ep + skip);
        // Split the location from the right: col, then line, then the path
        // (which may itself contain ':' on Windows).
        u32 c2 = loc.lastIndexOfByte((u8)':');
        if (c2 == String.notFound())
            {
            Stdio.error(Frontend.withNewline(msg));
            return;
            }
        String* head = loc.substringBytes((u32)0, c2);
        u32 c1 = head.lastIndexOfByte((u8)':');
        if (c1 == String.notFound())
            {
            Stdio.error(Frontend.withNewline(msg));
            return;
            }
        String* path = head.substringBytes((u32)0, c1);
        u32 line = Frontend.digitsOf(head.substringFromByte(c1 + (u32)1));
        u32 col = Frontend.digitsOf(loc.substringFromByte(c2 + (u32)1));
        String* out = String.withCString("");
        out.append(bold);
        out.append(loc);
        out.appendByte((u8)':');
        out.append(reset);
        out.appendByte((u8)' ');
        out.append(colour);
        out.appendCString(kind);
        out.append(reset);
        out.appendByte((u8)' ');
        out.append(text);
        Stdio.error(Frontend.withNewline(out));
        String* src = Files.readText(path);
        if (src == (String*)0 || line == (u32)0)
            return;
        Array* lines = src.splitOnByte((u8)'\n');
        if (line > lines.count())
            return;
        String* srcLine = (String*)lines.get(line - (u32)1);
        // Tabs become four spaces on the shown line, and the caret column
        // advances four for each tab before it. The line is copied byte for
        // byte, so a character past ASCII shows as written; columns count
        // UTF-16 units, as the lexer's do, so such a character advances the
        // caret one (two outside the BMP).
        String* shown = String.withCString(" ");
        u32 adjusted = (u32)0;
        u32 units = (u32)0;
        for (u32 i = (u32)0; i < srcLine.byteLength(); i = i + (u32)1)
            {
            u8 b = srcLine.byteAt(i);
            if ((b & (u8)$C0) == (u8)$80)
                {
                shown.appendByte(b);
                continue;
                }
            u32 w = b >= (u8)$F0 ? (u32)2 : (u32)1;
            bool before = units + (u32)1 < col;
            units = units + w;
            if (b == (u8)9)
                {
                shown.appendCString("    ");
                if (before)
                    adjusted = adjusted + (u32)4;
                }
            else
                {
                shown.appendByte(b);
                if (before)
                    adjusted = adjusted + w;
                }
            }
        Stdio.error(Frontend.withNewline(shown));
        String* caret = String.withCString("");
        caret.append(green);
        caret.appendByte((u8)' ');
        for (u32 i = (u32)0; i < adjusted; i = i + (u32)1)
            caret.appendByte((u8)' ');
        caret.appendByte((u8)'^');
        caret.append(reset);
        Stdio.error(Frontend.withNewline(caret));
        return;
        }

    }

    // `--migrate=0.3:0.4` names the version to compile AS — the base — and the one
    // being moved to. Only the base gates visibility; the second half records the
    // intent.
    String* migrateBaseOf(String* spec)
    {
    if (spec == 0)
        return (String*)0;
    for (u32 i = (u32)0; i < spec.byteLength(); i = i + (u32)1)
        if (spec.byteAt(i) == (u8)':')
            return spec.substringBytes((u32)0, i);
    return spec;
    }

// The TARGET's pointer width. The DWARF reader needs it because a struct's
// pad arithmetic depends on it: the back end re-sizes pointers, so a
// pointer-followed-by-member layout only reproduces the C offsets when the
// pads are computed at the width the pointer will actually occupy.
u32 ptrWidthFor(FeOptions* o)
    {
    String* t = o.target();
    if (t.equals(String.withCString("xt6502")) || t.equals(String.withCString("6502")))
        return (u32)2;
    if (t.equals(String.withCString("arm64")) || t.equals(String.withCString("x86_64")) || t.equals(String.withCString("win64")))
        return (u32)8;
    return (u32)4; // arm9, atarist, wasm32
    }

String* platformOf(FeOptions* o)
    {
    String* t = o.target();
    // The row's back end: arm64 for iOS and Android too (iOS resolves its
    // libraries from the arm64 support tree; stage 0 ships no support/ios
    // layer, docs/mobile/iOS.md), xt6502 for `6502` (#332).
    TargetRow* r = o.targetRow();
    if (r != (TargetRow*)0)
        return r.backend();
    // An unlisted target STOPS. It used to fall through to xt6502 — a REAL
    // platform — so wasm32, which was missing here, silently compiled against
    // the 6502 library: it built, it ran, and it printed nothing. A default
    // that is a valid answer can never announce itself, and the failure it
    // produces looks like a miscompile rather than a missing case.
    Stdio.printf("xc-fe: error: no library platform is mapped for target '%s'\n",
                 t.cString());
    Stdio.printf("       (every target this driver drives must be named in "
                 "platformOf; falling back to another platform's library would "
                 "build something that runs and does nothing)\n");
    driverExit((i32)2);
    return (String*)0;
    }

// `#import <c>` is automatic on a target with a real libc: the driver finds
// libc.so and reads the declarations out of its DWARF. This is the port's
// substitute — `support/<plat>/selfhost-iface/c.xc`, parsed like any source
// and then marked as what it is.
//
// `ambient` is the set of files whose declarations are not this module's to
// export. The stub joins it: in the reference these declarations come out of
// DWARF with no source position, and a library's interface does not publish
// them (`struct stat` and `timespec` were exported by every arm9 library that
// named `stat`).
void injectCInterface(Node* program, FeOptions* o, Array* tokens, Set* ambient, u32 xtcDecls)
    {
    String* root = supportRoot(o);
    if (root == 0)
        return;
    String* path = String.withCString("");
    path.append(root);
    path.appendCString("/");
    path.append(platformOf(o));
    path.appendCString("/selfhost-iface/c.xc");
    if (!Files.exists(path))
        return;
    String* src = Files.readText(path);
    if (src == 0)
        return;
    if (ambient != 0)
        ambient.add((Hashable*)String.withString(path));
    Lexer* lex = Lexer.with(src, path);
    Parser* parser = Parser.with(lex.tokenise());
    Node* iface = parser.parse();
    if (iface == 0)
        return;

    // Three rules, all the driver's. A libc name the source never mentions is
    // not declared at all (so the module's symbol list stays the used set); a
    // name the program already declares SHADOWS the libc one, because libc is
    // the lowest-precedence layer; and what survives goes in FRONT of the
    // program, as the driver's `[protos addObjectsFromArray:ast.declarations]`
    // does.
    Array* picked = Array.withCapacity((u32)8);
    // The unit's identifiers and the program's function names, as sets
    // (#335): one token scan and one declaration scan per libc function made
    // this O(libc functions x tokens) on every compile that reaches libc.
    Map* idents = identifierSet(tokens);
    Map* declared = functionNameSet(program);
    for (u32 i = (u32)0; i < iface.kidCount(); i = i + (u32)1)
        {
        Node* d = iface.kid(i);
        if (d.kind() != (u16)nkFunctionDecl)
            continue;
        if (d.name() == (String*)0 || idents.get((Hashable*)d.name()) == (Object*)0)
            continue;
        // Named at all, shadowed or not, is what makes libc a dependency:
        // the reference's "is any of its functions referenced" test.
        o.setLibcReferenced(true);
        if (declared.get((Hashable*)d.name()) != (Object*)0)
            continue;
        d.addFlag((u32)NF_CABI);
        picked.add((Object*)d);
        }
    // A libc function that takes `tms@` needs `struct tms` as well — and the
    // struct's own fields may name more. Only the ones REACHED this way go in:
    // the original registers every imported type but emits a layout for none
    // the module does not use, so injecting them all would print layouts the
    // oracle has not got.
    Array* needed = Array.withCapacity((u32)8);
    for (u32 i = (u32)0; i < picked.count(); i = i + (u32)1)
        {
        Node* d = (Node*)picked.get(i);
        noteStructRef(iface, needed, d.op());
        for (u32 k = (u32)0; k < d.kidCount(); k = k + (u32)1)
            if (d.kid(k).kind() == (u16)nkParam)
                noteStructRef(iface, needed, d.kid(k).op());
        }
    // The worklist grows as fields are walked, so this is a closure, not a scan.
    for (u32 i = (u32)0; i < needed.count(); i = i + (u32)1)
        {
        Node* st = (Node*)needed.get(i);
        for (u32 k = (u32)0; k < st.kidCount(); k = k + (u32)1)
            noteStructRef(iface, needed, st.kid(k).op());
        }
    // The prototypes go AFTER the imported xtc declarations, which the
    // reference prepends last and so puts first: an imported `-c` function
    // was listed after the libc ones in the module's IR, and before them in
    // the reference's. The structs stay at the front, where the reference's
    // type table has them.
    program.kids().insertAll((u32)0, needed);
    program.kids().insertAll(needed.count() + xtcDecls, picked);
    }

// `…/libGEM.so` -> `GEM`: the file name without its last extension and
// without a `lib` prefix — the reference's cLibraryNameFromPath.
// An imported xtc library names the C libraries its types come from (its
// interface's `cImports`), and the client re-reads them from the same library
// through the same DWARF reader: a REFERENCE, not a copy. A binding library
// exposes a C library's types (bmlib's `OBJECT*` is libGEM's OBJECT), and
// they are not the binding library's to describe; re-serialising them would
// let two libraries disagree about a layout. `metas` with each such library
// appended once, as the reference's cLibPaths; null (said) when one is not on
// the library search path.
Array* withLibraryCImports(Array* metas, Preprocessor* pp, Array* early)
    {
    Array* out = new Array();
    for (u32 i = (u32)0; i < metas.count(); i = i + (u32)1)
        out.add(metas.get(i));
    bool ok = true;
    for (u32 i = (u32)0; i < metas.count(); i = i + (u32)1)
        {
        String* text = IfaceImport.ifaceText((String*)metas.get(i));
        if (text == (String*)0)
            continue;
        JsonVal* root = JsonParser.parse(text);
        if (root == (JsonVal*)0 || root.kind() != (u8)5)
            continue;
        JsonVal* ci = root.member((u8*)"cImports");
        if (ci == (JsonVal*)0 || ci.kind() != (u8)4)
            continue;
        for (u32 k = (u32)0; k < ci.count(); k = k + (u32)1)
            {
            String* nm = ci.at(k).asStr();
            if (nm == (String*)0 || nm.byteLength() == (u32)0)
                continue;
            String* path = resolveCLibraryNamed(nm, pp.libraryPaths());
            if (path == (String*)0)
                {
                String* e = String.withCString("<import>:0:0: error: imported library needs C library '");
                e.append(nm);
                e.appendCString("' for its types, but lib");
                e.append(nm);
                e.appendCString(".so is not on the library search path — add -L");
                Frontend.holdEarly(early, e, true);
                ok = false;
                continue;
                }
            bool have = false;
            for (u32 j = (u32)0; j < out.count() && !have; j = j + (u32)1)
                if (((String*)out.get(j)).equals(path))
                    have = true;
            if (!have)
                out.add((Object*)path);
            }
        }
    return ok ? out : (Array*)0;
    }

// lib<name>.dylib or lib<name>.so in the first library directory that has
// one (the macOS host's extension first), or null. As the reference's
// resolveCLibraryNamed.
String* resolveCLibraryNamed(String* name, Array* dirs)
    {
    for (u32 i = (u32)0; dirs != (Array*)0 && i < dirs.count(); i = i + (u32)1)
        {
        String* dir = (String*)dirs.get(i);
        for (u32 e = (u32)0; e < (u32)2; e = e + (u32)1)
            {
            String* cand = String.withCString("lib");
            cand.append(name);
            cand.appendCString(e == (u32)0 ? ".dylib" : ".so");
            String* p = dir.appendingPathComponent(cand);
            if (Files.existsExact(p))
                return p;
            }
        }
    return (String*)0;
    }

String* cLibraryName(String* path)
    {
    String* base = path.lastPathComponent();
    u32 dot = String.notFound();
    for (u32 i = (u32)0; i < base.byteLength(); i = i + (u32)1)
        if (base.byteAt(i) == (u8)'.')
            dot = i;
    if (dot != String.notFound() && dot > (u32)0)
        base = base.substringBytes((u32)0, dot);
    if (base.hasPrefix(String.withCString("lib")))
        base = base.substringFromByte((u32)3);
    return base;
    }

// If `spelling` names a struct the stub declares, add that declaration to
// `outNeeded` (once). Pointer and array suffixes are not part of the name.
void noteStructRef(Node* iface, Array* outNeeded, String* spelling)
    {
    if (spelling == 0)
        return;
    String* base = String.withCString("");
    for (u32 i = (u32)0; i < spelling.byteLength(); i = i + (u32)1)
        {
        u8 c = spelling.byteAt(i);
        if (c == (u8)'*' || c == (u8)'[')
            break;
        base.appendByte(c);
        }
    if (base.byteLength() == (u32)0)
        return;
    for (u32 i = (u32)0; i < outNeeded.count(); i = i + (u32)1)
        if (((Node*)outNeeded.get(i)).name().equals(base))
            return;
    for (u32 i = (u32)0; i < iface.kidCount(); i = i + (u32)1)
        {
        Node* d = iface.kid(i);
        if (d.kind() != (u16)nkStructDecl && d.kind() != (u16)nkTypedefDecl)
            continue;
        if (!d.name().equals(base))
            continue;
        outNeeded.add((Object*)d);
        return;
        }
    }

// Every name an identifier token in the unit spells. The driver's test of
// whether a libc function is used is exactly this — a token scan, not a
// resolved call — so an unused libc symbol never reaches the IR.
Map* identifierSet(Array* tokens)
    {
    Map* set = new Map();
    for (u32 i = (u32)0; i < tokens.count(); i = i + (u32)1)
        {
        Token* t = (Token*)tokens.get(i);
        if (t.type() != (u16)tokIdentifier || t.value() == 0)
            continue;
        set.set((Hashable*)t.value(), (Object*)t.value());
        }
    return set;
    }

// The names of the functions the program declares.
Map* functionNameSet(Node* program)
    {
    Map* set = new Map();
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        if (d.kind() != (u16)nkFunctionDecl)
            continue;
        // The accessor is read ONCE: calling it twice in one `&&` on a
        // downcast result miscompiles on arm64 (private:docs/bugs/025).
        String* dn = d.name();
        if (dn != 0)
            set.set((Hashable*)dn, (Object*)dn);
        }
    return set;
    }

// The conformance itable is emitted by the native backends; the 6502 does not
// carry one, so the helper would be dead weight there and is not injected.
//
// wasm32 DOES carry one. It was missing from this list while the reference's
// matching gate (XTCompilerDriver.m, `useWasm32Backend`) had it, so the shipped
// compiler emitted no `$itab`/`$itbl` data at all for wasm — 20 metadata
// segments against the reference's 68 — and a program that stored a callback
// trapped inside _xtc_weak_register on memory that was never laid out (bug
// 083). The two gates are the same list written twice; keep them the same
// length.
bool carriesItable(FeOptions* o)
    {
    return layoutRow(o).itables();
    }

// Does a call through a protocol go through the itable rather than a vtable
// slot? A slot number is only good inside the program that numbered it. arm9
// always links as several modules. On arm64 (and iOS and Android, which use its
// back end), x86_64 and wasm32 the same is true of a library build, a `-c`
// object, and a program that imports an xtc library: each numbers the
// protocols it sees itself, and nothing can make the numbers agree for a
// protocol the library does not declare. A library's `h.hash()` on a client's
// `Hashable*` read the library's slot 92 out of a 19-entry client vtable (bug
// 266). The itable is keyed by the protocol's name-derived id and the method's
// declaration index, which every module derives alike, so no numbering has to
// cross the interface. win64 joined them with its DLLs (bug 255).
bool itableDispatchOf(FeOptions* o, bool importsLibrary)
    {
    TargetRow* r = layoutRow(o);
    if (r.itableAlways())
        return true;
    return r.itables() && (o.libraryBuild() || importsLibrary);
    }

// The helper takes the object's ALREADY-VALIDATED vtable pointer: the caller
// reads obj[0] and passes null when it is a non-vtable class's small class-id
// or the object itself is null. Given a real vtable it reads the itable at
// slot 1 and scans the (protoId, &table) pairs for `pid`.
void injectConformanceHelper(Node* program)
    {
    String* src = String.withCString("");
    src.appendCString("bool _xtc_obj_conforms(pointer vtbl, u32 pid) {\n");
    src.appendCString("  if (vtbl == (pointer)0) { return false; }\n");
    src.appendCString("  pointer* vp = (pointer*)vtbl;\n");
    src.appendCString("  pointer itab = vp[1];\n");
    src.appendCString("  if (itab == (pointer)0) { return false; }\n");
    src.appendCString("  pointer* ip = (pointer*)itab;\n");
    src.appendCString("  i32 k = (i32)0;\n");
    src.appendCString("  while (ip[k + k] != (pointer)0) {\n");
    src.appendCString("    if ((u32)ip[k + k] == pid) { return true; }\n");
    src.appendCString("    k = k + (i32)1;\n");
    src.appendCString("  }\n");
    src.appendCString("  return false;\n");
    src.appendCString("}\n");
    Lexer* lex = Lexer.with(src, String.withCString("<conformance-helper>"));
    Parser* parser = Parser.with(lex.tokenise());
    Node* synth = parser.parse();
    if (synth == 0)
        return;
    for (u32 i = (u32)0; i < synth.kidCount(); i = i + (u32)1)
        {
        // Marked SYNTH so it stays out of the module's INTERFACE: the helper is
        // the compiler's, injected into every itable-carrying unit, and a
        // library that published it would hand a client a second definition of
        // something the client already has.
        synth.kid(i).addFlag((u32)NF_SYNTH);
        program.add(synth.kid(i));
        }
    }

// The class layout a library and its clients share (#1572). A program calls
// an xc library's classes through the slots its compiler numbered, so a
// library built with another layout must not load in its place: each library
// defines `__xcc_class_abi_<generation>_<id>`, its id (its name as built:
// libtls-1-1.dylib is `tls_1_1`) recorded in its interface, and each module
// that imports xc libraries holds the address of every one's symbol. The
// loader then refuses a library of another generation by name, per library
// (one shared name would bind to whichever library the link found it in).
// A library whose interface has no id was built before there was one, and is
// refused here. Generation 2 is xcc 1.1's layout (method slots per class,
// #1570). Targets with a dynamic loader for these libraries only. On wasm32
// the library exports the symbol and the app's loader (loader.js.in) checks
// every library it loads for it before instantiating any, so the app holds
// no reference of its own.
u32 classAbiGeneration(void)
{
    return (u32)2;
}

String* libraryAbiId(String* output)
{
    if (output == (String*)0)
        return (String*)0;
    String* b = output.lastPathComponent();
    if (b.hasPrefix(String.withCString("lib")))
        b = b.substringFromByte((u32)3);
    u32 dot = b.indexOfByte((u8)'.');
    if (dot != String.notFound())
        b = b.substringBytes((u32)0, dot);
    String* id = String.withCString("");
    for (u32 i = (u32)0; i < b.byteLength(); i = i + (u32)1)
        {
        u8 c = b.byteAt(i);
        bool ok = (c >= (u8)'a' && c <= (u8)'z') || (c >= (u8)'A' && c <= (u8)'Z') || (c >= (u8)'0' && c <= (u8)'9');
        id.appendByte(ok ? c : (u8)'_');
        }
    return id.byteLength() > (u32)0 ? id : (String*)0;
}

// A client's half of the load-time checks of a library's globals (#1635)
// and classes (#1784): for each library global or class the unit's source
// names (an identifier token), an `extern` of the symbol the library defines
// for it (IfaceImport.globalAbiSymbol, from the type the interface gives the
// global; IfaceImport.classLayoutSymbols, from the class's record) and a
// static reference to it, so the loader binds it and refuses a library whose
// global changed type or whose class changed layout. Only what the unit
// names: a change to anything else breaks nothing. The targets
// injectClassAbi serves; on wasm32 the reference is an import from the
// library's package.
void injectGlobalAbi(Node* program, FeOptions* o, Array* ifaces, Array* tokens)
{
    String* cpu = layoutRow(o).cpu();
    if (!cpu.equals(String.withCString("wasm32")) && !cpu.equals(String.withCString("arm64"))
        && !cpu.equals(String.withCString("x86_64")))
        return;
    Set* named = new Set();
    for (u32 i = (u32)0; tokens != (Array*)0 && i < tokens.count(); i = i + (u32)1)
        {
        Token* t = (Token*)tokens.get(i);
        if (t.type() == (u16)tokIdentifier)
            named.add((Hashable*)t.value());
        }
    // The classes it names, and each one's ancestors, through every
    // interface: a class's check covers its own record, and its parent's
    // covers the parent's (IfaceImport.classLayoutSig).
    Set* classes = new Set();
    Array* todo = named.allObjects();
    while (todo.count() > (u32)0)
        {
        String* c = (String*)todo.get(todo.count() - (u32)1);
        todo.removeLast();
        if (classes.contains((Hashable*)c))
            continue;
        classes.add((Hashable*)c);
        for (u32 i = (u32)0; i < ifaces.count(); i = i + (u32)1)
            {
            String* p = (String*)((IfaceImport*)ifaces.get(i)).classParents().get((Hashable*)c);
            if (p == (String*)0)
                continue;
            if (!classes.contains((Hashable*)p))
                todo.add((Object*)p);
            break;
            }
        }
    Set* done = new Set();
    Set* doneClasses = new Set();
    for (u32 i = (u32)0; i < ifaces.count(); i = i + (u32)1)
        {
        IfaceImport* im = (IfaceImport*)ifaces.get(i);
        Array* gs = im.declaredGlobals().allObjects().sorted();   // in name order, as the reference
        for (u32 j = (u32)0; j < gs.count(); j = j + (u32)1)
            {
            String* g = (String*)gs.get(j);
            if (!named.contains((Hashable*)g) || done.contains((Hashable*)g))
                continue;
            done.add((Hashable*)g);
            injectStampRef(program, im, IfaceImport.globalAbiSymbol(g, im.globalType(g)),
                           String.withFormat("__xcc_gabi_ref_%s", g.cString()));
            }
        // …and each library class it names, or an ancestor of one (#1784):
        // the class's layout check.
        Array* cs = im.classStamps().allKeys().sorted();
        for (u32 j = (u32)0; j < cs.count(); j = j + (u32)1)
            {
            String* c = (String*)cs.get(j);
            if (!classes.contains((Hashable*)c) || doneClasses.contains((Hashable*)c))
                continue;
            doneClasses.add((Hashable*)c);
            injectStampRef(program, im, (String*)im.classStamps().get((Hashable*)c),
                           String.withFormat("__xcc_clay_ref_%s", c.cString()));
            }
        }
}

// `extern u8 <sym>;` and a static reference to it, the compiler's own, in the
// library's package on wasm32.
void injectStampRef(Node* program, IfaceImport* im, String* sym, String* ref)
{
    String* src = String.withFormat("extern u8 %s;\nstatic pointer %s = (pointer)&%s;\n",
                                    sym.cString(), ref.cString(), sym.cString());
    Lexer* lex = Lexer.with(src, String.withCString("<library-abi>"));
    Parser* parser = Parser.with(lex.tokenise());
    Node* synth = parser.parse();
    for (u32 k = (u32)0; synth != (Node*)0 && k < synth.kidCount(); k = k + (u32)1)
        {
        Node* n = synth.kid(k);
        // SYNTH: the compiler's, not part of the module's interface.
        n.addFlag((u32)NF_SYNTH);
        if (n.hasFlag((u32)NF_EXTERN) && im.pkg() != (String*)0)
            n.setPkg(im.pkg());
        program.add(n);
        }
}

bool injectClassAbi(Node* program, FeOptions* o, Array* libs, Array* ids)
{
    String* cpu = layoutRow(o).cpu();
    bool wasm = cpu.equals(String.withCString("wasm32"));
    if (!wasm && !cpu.equals(String.withCString("arm64")) && !cpu.equals(String.withCString("x86_64")))
        return true;
    String* gen = String.withFormat("%u", classAbiGeneration());
    String* src = String.withCString("");
    String* own = (String*)0;
    if (o.emitLib())
        {
        own = libraryAbiId(o.output());
        if (own != (String*)0)
            {
            src.appendCString("i32 __xcc_class_abi_");
            src.append(gen);
            src.appendCString("_");
            src.append(own);
            src.appendCString("(void) { return (i32)");
            src.append(gen);
            src.appendCString("; }\n");
            o.setAbiId(own);
            // libRuntime (--emit-runtime) is built from the same files as
            // libRuntimeSupport and exports every class it does, with fewer
            // in its interface: it serves a C or C++ object compiled for
            // libRuntimeSupport too, in a program that takes libRuntime for
            // its xc objects or libraries (one runtime per process, #1782).
            if (o.runtimeMembers() != (Array*)0 && !o.runtimeAllStd()
                && !own.equals(String.withCString("RuntimeSupport")))
                {
                src.appendCString("i32 __xcc_class_abi_");
                src.append(gen);
                src.appendCString("_RuntimeSupport(void) { return (i32)");
                src.append(gen);
                src.appendCString("; }\n");
                }
            }
        }
    Map* seen = new Map();
    for (u32 i = (u32)0; i < libs.count(); i = i + (u32)1)
        {
        String* id = (String*)ids.get(i);
        if (id.byteLength() == (u32)0)
            {
            Stdio.printf("xcc: error: '%s' was built by an older xcc: its interface names no class layout, so a "
                         "program built here could call its classes through the wrong slots; rebuild it with "
                         "this xcc\n", ((String*)libs.get(i)).cString());
            return false;
            }
        if (wasm || seen.get((Hashable*)id) != (Object*)0 || (own != (String*)0 && id.equals(own)))
            continue;
        seen.set((Hashable*)id, (Object*)id);
        String* sym = String.withCString("__xcc_class_abi_");
        sym.append(gen);
        sym.appendCString("_");
        sym.append(id);
        src.appendCString("i32 ");
        src.append(sym);
        src.appendCString("(void);\nstatic pointer __xcc_class_abi_ref_");
        src.append(id);
        src.appendCString(" = (pointer)&");
        src.append(sym);
        src.appendCString(";\n");
        }
    if (src.byteLength() == (u32)0)
        return true;
    Lexer* lex = Lexer.with(src, String.withCString("<class-abi>"));
    Parser* parser = Parser.with(lex.tokenise());
    Node* synth = parser.parse();
    if (synth == 0)
        return true;
    for (u32 i = (u32)0; i < synth.kidCount(); i = i + (u32)1)
        {
        // SYNTH: the compiler's, not part of the module's interface.
        synth.kid(i).addFlag((u32)NF_SYNTH);
        program.add(synth.kid(i));
        }
    return true;
}

// The FNV-1a hash of a class table's class names and imported tables, which
// fixes the generated code and so the table's symbol (#2148).
static u32 classTableHash(Array* names, Array* imported)
    {
    String* key = String.withCString("");
    for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
        {
        key.appendCString("C ");
        key.append((String*)names.get(i));
        key.appendCString("\n");
        }
    for (u32 i = (u32)0; i < imported.count(); i = i + (u32)1)
        {
        key.appendCString("I ");
        key.append((String*)imported.get(i));
        key.appendCString("\n");
        }
    u32 h = (u32)2166136261;
    for (u32 i = (u32)0; i < key.byteLength(); i = i + (u32)1)
        {
        h = h ^ (u32)key.byteAt(i);
        h = h * (u32)16777619;
        }
    return h;
    }

// The bucket list of a class hash table: names in index order placed by
// FNV-1a with linear probing, each slot index + 1 or 0 (#2148).
static String* classTableBuckets(Array* names, u32 size)
    {
    u32 n = names.count();
    u32* buckets = new u32[size];
    for (u32 i = (u32)0; i < size; i = i + (u32)1)
        buckets[i] = (u32)0;
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        {
        String* nm = (String*)names.get(i);
        u32 nh = (u32)2166136261;
        for (u32 j = (u32)0; j < nm.byteLength(); j = j + (u32)1)
            {
            nh = nh ^ (u32)nm.byteAt(j);
            nh = nh * (u32)16777619;
            }
        u32 b = nh & (size - (u32)1);
        while (buckets[b] != (u32)0)
            b = (b + (u32)1) & (size - (u32)1);
        buckets[b] = i + (u32)1;
        }
    String* bl = String.withCString("");
    for (u32 i = (u32)0; i < size; i = i + (u32)1)
        {
        if (i > (u32)0)
            bl.appendCString(", ");
        bl.appendFormat("%lu", (i32)buckets[i]);
        }
    return bl;
    }

// The statements returning a new instance of class k, k in [lo, hi): a
// binary search of k over the names. As the reference's XTClassTableMake.
static void classTableMake(String* src, Array* names, u32 lo, u32 hi)
    {
    if (hi - lo == (u32)1)
        {
        src.appendCString("return (Object*)new ");
        src.append((String*)names.get(lo));
        src.appendCString("();\n");
        return;
        }
    u32 mid = (lo + hi) / (u32)2;
    src.appendFormat("if (k < (i32)%lu)\n{\n", (i32)mid);
    classTableMake(src, names, lo, mid);
    src.appendCString("}\n");
    classTableMake(src, names, mid, hi);
    }

// The static arrays of a class hash table: the names, the buckets, a factory
// per class, and the callbacks that run them (#2148).
static void classTableDefs(String* src, String* hs, Array* names, u32 size)
    {
    u32 n = names.count();
    // The names as one run of bytes, each ended by a 0, and each one's offset
    // in it: integers alone, so the table is static data with no relocation
    // and no load-time constructor fills it. As the reference.
    String* nb = String.withCString("");
    String* no = String.withCString("");
    u32 at = (u32)0;
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        {
        if (i > (u32)0)
            no.appendCString(", ");
        no.appendFormat("%lu", (i32)at);
        String* nm = (String*)names.get(i);
        for (u32 j = (u32)0; j < nm.byteLength(); j = j + (u32)1)
            {
            if (at > (u32)0)
                nb.appendCString(", ");
            nb.appendFormat("%u", (u32)nm.byteAt(j));
            at = at + (u32)1;
            }
        if (at > (u32)0)
            nb.appendCString(", ");
        nb.appendCString("0");
        at = at + (u32)1;
        }
    src.appendCString("static u8 _xtc_cnb_");
    src.append(hs);
    src.appendCString("[");
    src.appendFormat("%lu", (i32)at);
    src.appendCString("] = { ");
    src.append(nb);
    src.appendCString(" };\n");
    src.appendCString("static u32 _xtc_co_");
    src.append(hs);
    src.appendCString("[");
    src.appendFormat("%lu", (i32)n);
    src.appendCString("] = { ");
    src.append(no);
    src.appendCString(" };\n");
    String* bl = classTableBuckets(names, size);
    src.appendCString("static u32 _xtc_cb_");
    src.append(hs);
    src.appendCString("[");
    src.appendFormat("%lu", (i32)size);
    src.appendCString("] = { ");
    src.append(bl);
    src.appendCString(" };\n");
    // A new instance of class k, by its index: a function rather than a
    // table of function pointers, for the same reason. A binary search of k,
    // so a hit takes log2(n) tests, not n. As the reference.
    src.appendCString("static Object* _xtc_cf_");
    src.append(hs);
    src.appendCString("(i32 k)\n{\nif (k < (i32)0 || k >= (i32)");
    src.appendFormat("%lu", (i32)n);
    src.appendCString(")\n    return (Object*)0;\n");
    classTableMake(src, names, (u32)0, n);
    src.appendCString("}\n");
    }

// The body of a class table function: the hash lookup, then each imported
// module's table in order (#2148).
static void classTableBody(String* body, String* hs, u32 n, u32 size, Array* imported)
    {
    if (n > (u32)0)
        {
        body.appendCString("i32 k = _xtc_class_at(name, _xtc_cnb_");
        body.append(hs);
        body.appendCString(", _xtc_co_");
        body.append(hs);
        body.appendCString(", _xtc_cb_");
        body.append(hs);
        body.appendCString(", (u32)");
        body.appendFormat("%lu", (i32)(size - (u32)1));
        body.appendCString(");\nif (k >= (i32)0)\n    return _xtc_cf_");
        body.append(hs);
        body.appendCString("(k);\n");
        }
    if (imported.count() > (u32)0)
        {
        // The first library's answer is `o`'s first value: an initialiser
        // overwritten at once was a dead store, warned in every program
        // that imports libRuntime (2026-11-03). As the reference.
        for (u32 i = (u32)0; i < imported.count(); i = i + (u32)1)
            {
            body.appendCString(i == (u32)0 ? "Object* o = " : "o = ");
            body.append((String*)imported.get(i));
            body.appendCString("(name);\nif (o != (Object*)0) return o;\n");
            }
        }
    body.appendCString("return (Object*)0;\n}\n");
    }

// Emit `src`'s class-name functions (not on m68k), class hash table and table
// function; returns the table function's name (`_xtc_cnew_<hash>`).
static String* classTableSource(String* src, Array* names, Array* imported, bool m68k)
    {
    if (!m68k)
        for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
            {
            String* n = (String*)names.get(i);
            src.appendCString("String* _xtc_cname_");
            src.append(n);
            src.appendCString("(void)\n{\nreturn String.withCString(\"");
            src.append(n);
            src.appendCString("\");\n}\n");
            }
    String* hs = String.withCString("");
    hs.appendFormat("%lu", (i32)classTableHash(names, imported));
    String* table = String.withCString("_xtc_cnew_");
    table.append(hs);
    u32 n = names.count();
    u32 size = (u32)0;
    if (n > (u32)0)
        {
        size = (u32)8;
        while (size < n * (u32)2)
            size = size * (u32)2;
        classTableDefs(src, hs, names, size);
        }
    String* body = String.withCString("{\n");
    classTableBody(body, hs, n, size, imported);
    for (u32 i = (u32)0; i < imported.count(); i = i + (u32)1)
        {
        src.appendCString("Object* ");
        src.append((String*)imported.get(i));
        src.appendCString("(String* name);\n");
        }
    src.appendCString("Object* ");
    src.append(table);
    src.appendCString("(String* name)\n");
    src.append(body);
    return table;
    }

// Runtime class names: the per-module half of `Object.className()` and
// `Object.newInstanceOfClass(name)` (support/generic/lib/Object.xc), mirrored
// from the reference's `injectClassNames:`. Generated as SOURCE, so it needs no
// IR or back-end support:
//
//   String* _xtc_cname_<C>(void)          one per class; the lowering puts its
//                                         address in C's itable, where
//                                         className() finds it
//   Object* _xtc_cnew_<hash>(String* n)   name n looked up in the module's
//                                         class hash table (names, buckets, a
//                                         callback per class that runs `new
//                                         C()`); then each imported module's
//                                         table
//   Object* _xtc_class_new(String* n)     the root, in the module that holds
//                                         main (or the library)
//   String* _xtc_class_name(Object* o)    m68k only: downcasts, most derived
//                                         class first
//
// The table is emitted for a library or `-c` object, for a module that
// imports another xc module, and for one that calls either method. A call is
// found by sema, where it resolves to Object's method (Sema.noteClassNameUse),
// so this pass is built without the table and Frontend.lower starts again
// with `o.classNames()` set when one is found. Otherwise only the root is
// emitted, returning null, and dead-function elimination drops it. The
// table's name is a hash of its class names and imported tables, so equal
// tables merge at link and different ones cannot collide.
//
// Returns true when a call would change what is emitted here: the program has
// the library Object, and nothing else has already switched the table on.
bool injectClassNames(Node* program, FeOptions* o, Array* ifaces, u32 xtcImports)
    {
    o.setClassTable((String*)0);
    bool haveObject = false;
    bool definesMain = false;
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        if (d.kind() == (u16)nkClassDecl)
            {
            // Object from libRuntimeSupport's interface counts too (#566,
            // --foundation-lib): the program's classes still need their names.
            if ((d.hasFlag((u32)NF_EXTERNAL) && !o.foundationLib()) || d.isCategory()
                || !d.name().equals(String.withCString("Object")))
                continue;
            for (u32 j = (u32)0; j < d.kidCount(); j = j + (u32)1)
                {
                Node* m = d.kid(j);
                if (m.kind() == (u16)nkMethodDecl && m.name() != (String*)0 &&
                    m.name().equals(String.withCString("newInstanceOfClass")))
                    haveObject = true;
                }
            }
        else if (d.kind() == (u16)nkFunctionDecl)
            {
            if (d.name() != (String*)0 && d.name().equals(String.withCString("main")) && IfaceWrite.hasBody(d))
                definesMain = true;
            }
        }
    if (!haveObject)
        return false;
    bool m68k = layoutRow(o).cpu().equals(String.withCString("m68k"));
    bool always = !m68k && (o.libraryBuild() || xtcImports > (u32)0);
    bool emit = o.classNames() || always;
    bool isRoot = !o.compileOnly() || definesMain || o.classRoot();

    // The classes this module defines, by name. `$` cannot occur in a name
    // anybody wrote: those are the compiler's own (block shapes).
    Map* byName = new Map();
    Array* names = new Array();
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        if (d.kind() != (u16)nkClassDecl || d.hasFlag((u32)NF_EXTERNAL) || d.isCategory())
            continue;
        if (d.name().indexOfByte((u8)'$') != String.notFound())
            continue;
        // Nor the tensor classes (`__tensor_<T>_<R>`): values made by `new
        // tensor<T, R>(…)` alone, which every module writes for itself; nor
        // the blocks of tensor kernels (`__tkc_<hash>`). As the reference.
        if (d.name().hasPrefix(String.withCString("__tensor_")) || d.name().hasPrefix(String.withCString("__tkc_")))
            continue;
        if (byName.get((Hashable*)d.name()) == (Object*)0)
            names.add((Object*)d.name());
        byName.set((Hashable*)d.name(), (Object*)d);
        }
    Vtable.sortStrings(names);

    String* src = String.withCString("");
    String* table = (String*)0;
    if (emit)
        {
        Array* imported = new Array();
        for (u32 i = (u32)0; i < ifaces.count(); i = i + (u32)1)
            {
            String* t = ((IfaceImport*)ifaces.get(i)).classTab();
            if (t == (String*)0)
                continue;
            bool seen = false;
            for (u32 k = (u32)0; k < imported.count(); k = k + (u32)1)
                if (((String*)imported.get(k)).equals(t))
                    seen = true;
            if (!seen)
                imported.add((Object*)t);
            }
        table = classTableSource(src, names, imported, m68k);
        }
    if (isRoot)
        {
        src.appendCString("Object* _xtc_class_new(String* name)\n{\n");
        if (table != (String*)0)
            {
            src.appendCString("return ");
            src.append(table);
            src.appendCString("(name);\n}\n");
            }
        else
            src.appendCString("return (Object*)0;\n}\n");
        }
    if (m68k && isRoot)
        {
        src.appendCString("String* _xtc_class_name(Object* o)\n{\n");
        if (emit)
            {
            // Most derived first, so the first downcast that succeeds names the
            // receiver's own class rather than one of its ancestors.
            Array* depth = new Array();
            u32 maxDepth = (u32)0;
            for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
                {
                u32 k = (u32)0;
                Node* c = (Node*)byName.get((Hashable*)names.get(i));
                while (c != (Node*)0 && !c.name().equals(String.withCString("Object")) && k <= byName.count())
                    {
                    k = k + (u32)1;
                    String* pn = c.op();
                    if (pn == (String*)0 || pn.equals(String.withCString("-")))
                        pn = String.withCString("Object");
                    c = (Node*)byName.get((Hashable*)pn);
                    }
                depth.add((Object*)Number.withU32(k));
                if (k > maxDepth)
                    maxDepth = k;
                }
            for (u32 dp = maxDepth + (u32)1; dp > (u32)0; dp = dp - (u32)1)
                for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
                    {
                    if (((Number*)depth.get(i)).asU32() != dp - (u32)1)
                        continue;
                    String* n = (String*)names.get(i);
                    src.appendCString("if ((");
                    src.append(n);
                    src.appendCString("* ?)o != (");
                    src.append(n);
                    src.appendCString("*)0) return String.withCString(\"");
                    src.append(n);
                    src.appendCString("\");\n");
                    }
            }
        src.appendCString("return (String*)0;\n}\n");
        }
    // A program taking the standard library from libRuntimeSupport (#566):
    // the library's newInstanceOfClass asks this root first, so its Coder
    // finds the program's classes. A load-time constructor.
    if (emit && o.foundationLib() && !m68k)
        src.appendCString("void _xtc_class_root_init(void)\n{\n_xtc_set_class_root(&_xtc_class_new);\n}\n");
    bool switchable = !emit;
    if (src.byteLength() == (u32)0)
        return switchable;

    Lexer* lex = Lexer.with(src, String.withCString("<class-names>"));
    Parser* parser = Parser.with(lex.tokenise());
    parser.addTypeName(String.withCString("Object"));
    parser.addTypeName(String.withCString("String"));
    for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
        parser.addTypeName((String*)names.get(i));
    Node* synth = parser.parse();
    if (synth == 0)
        return switchable;
    // wasm32: a table imported from a library resolves in that library's
    // package, like every other function it exports.
    for (u32 i = (u32)0; i < ifaces.count(); i = i + (u32)1)
        {
        IfaceImport* im = (IfaceImport*)ifaces.get(i);
        if (im.classTab() == (String*)0 || im.pkg() == (String*)0)
            continue;
        for (u32 k = (u32)0; k < synth.kidCount(); k = k + (u32)1)
            {
            Node* d = synth.kid(k);
            if (d.kind() == (u16)nkFunctionDecl && !IfaceWrite.hasBody(d) && d.name().equals(im.classTab()))
                d.setPkg(im.pkg());
            }
        }
    o.setClassTable(table);
    for (u32 i = (u32)0; i < synth.kidCount(); i = i + (u32)1)
        {
        Node* d = synth.kid(i);
        if (d.kind() == (u16)nkFunctionDecl && d.name() != (String*)0
            && d.name().equals(String.withCString("_xtc_class_root_init")))
            d.addFlag((u32)NF_MODINIT);
        program.add(d);
        }
    return switchable;
    }

// Is there a `Platform.xc` on the search path? That is what gates the implicit
// prelude — a bare tree, or a target without one, must not fail every compile
// on a missing include.
bool hasPlatformPrelude(FeOptions* o)
    {
    for (u32 i = (u32)0; i < o.incs().count(); i = i + (u32)1)
        {
        String* p = String.withCString(((String*)o.incs().get(i)).cString());
        p.appendCString("/Platform.xc");
        if (Files.exists(p))
            return true;
        }
    return false;
    }

// The target's NATIVE pointer width, which is what `sizeof` reports and what
// every struct offset is summed from. It has to agree with the backend's own
// or the opt passes fold an address the backend then disagrees with.
// Bytes of element COUNT in the allocation header — what `.length` and
// `for (v in heapPtr)` read back. NOT the pointer width: arm9 and atarist
// share a 4-byte pointer but hold 4- and 2-byte counts. Hard-wired to 2 once,
// which truncated every array over 65535 elements AND, because for-in takes
// the same call, silently shortened iteration (bug 234).
u32 countWidthOf(FeOptions* o)
    {
    // The row's: 8 on the 64-bit targets, whose header holds 8, so `.length`
    // is u64 there and for-in and slices count in u64 — an array of more than
    // 2^32 elements reported a wrapped length and iterated only that many
    // (owner, 2026-11-24, #321). 4 on arm9 and wasm32. 2 on m68k, whose header
    // is [count:2][elemSize:2]; xt6502 writes no count at all and its
    // `.length` soft-fails at compile time.
    return layoutRow(o).countWidth();
    }

// The target row the layout and dispatch columns are read from: the one the
// driver handed over, or the front end's own target's. A target with no row
// has no layout to give.
TargetRow* layoutRow(FeOptions* o)
    {
    TargetRow* r = o.targetRow();
    if (r == (TargetRow*)0)
        {
        Stdio.printf("xc-fe: error: no target row for platform '%s'\n", platformOf(o).cString());
        driverExit((i32)2);
        }
    return r;
    }

// Does the target keep arrays of instances in the class-array arena, so
// `&arr[i]` can be held (#636 3b)? The rows whose runtime has it: arm64
// macOS, iOS, Android and Linux (tagged pointers), and x86-64 Linux, glibc or
// -static musl, and Windows (a low arena), wasm32 (ClassArena.xc), and arm9
// (its runtime's arena, tested by retain and release). Not yet m68k or
// xt6502. A
// checked build's checks find an element's array through the arena too.
// The rows whose arena costs their retain and release, so a program takes it
// only where it may be pointed into (#636): arm9.
bool arenaOnDemand(FeOptions* o)
    {
    return o.targetRow() != (TargetRow*)0 && o.targetRow().name().equals(String.withCString("armv7-xtos"));
    }

// Whether the program defines main (with a body).
bool definesMainIn(Node* program)
    {
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        if (d.kind() == (u16)nkFunctionDecl && d.name() != (String*)0
            && d.name().equals(String.withCString("main")) && IfaceWrite.hasBody(d))
            return true;
        }
    return false;
    }

bool classArrayPointersOf(FeOptions* o)
    {
    if (o.targetRow() == (TargetRow*)0)
        return false;
    String* n = o.targetRow().name();
    return n.equals(String.withCString("arm64-macos")) || n.equals(String.withCString("arm64-ios"))
           || n.equals(String.withCString("arm64-ios-sim")) || n.equals(String.withCString("arm64-android"))
           || n.equals(String.withCString("arm64-linux")) || n.equals(String.withCString("x86_64-linux"))
           || n.equals(String.withCString("x86_64-linux-musl")) || n.equals(String.withCString("x86_64-windows"))
           || n.equals(String.withCString("wasm32-web"))
           // arm9's arena is in rtgen-arm9.s, which the in-house link takes; a gcc
           // link (--no-self-host) builds a runtime without one.
           || (n.equals(String.withCString("armv7-xtos")) && !o.noClassArena())
           // The Atari ST: ClassArena.xc, imported once sema finds `&arr[i]`.
           || isAtariRow(o)
           // xt6502: the class-array banks of its heap runtime (ca.asm).
           || n.equals(String.withCString("6502-xt"));
    }

// The xt6502 row, whose class-array arena is its heap runtime's class-array
// banks (#636, ca.asm), used by a program that takes `&arr[i]`.
bool isXt6502Row(FeOptions* o)
    {
    return o.targetRow() != (TargetRow*)0 && o.targetRow().name().equals(String.withCString("6502-xt"));
    }

// The rows whose class-array arena is ClassArena.xc, imported into a program
// that takes `&arr[i]` of a heap array of instances (#636): the Atari ST, and
// wasm32, where a program without it once took the arena all the same and
// with it the cost and the risk of a path it never needed (#1341).
bool isAtariRow(FeOptions* o)
    {
    if (o.targetRow() == (TargetRow*)0)
        return false;
    String* n = o.targetRow().name();
    return n.equals(String.withCString("m68k-tos")) || n.equals(String.withCString("m68030-tos"))
           || n.equals(String.withCString("wasm32-web"));
    }

u32 pointerWidthOf(FeOptions* o)
    {
    // The row's: 8, 4, or 3 for xt6502 ([addr-lo, addr-hi, bank]). wasm32 was
    // once missing from a list here and inherited the 6502's three bytes, so
    // structs had 3-byte pointer fields the back end loaded as 4 (bug 083;
    // private:docs/Design/type-width-invariant.md). It surfaces as a wrong
    // address, not a layout error.
    return layoutRow(o).pointerWidth();
    }

// Struct FIELD alignment cap (blewit #5): fields align to min(natural, cap),
// and the offsets land in the IR layout, which every backend reads verbatim.
// 8 = full C natural alignment on the register targets; 2 = the m68k C ABI;
// 1 = the xt6502's tightly packed layout, unchanged. The mirror of the
// original driver's setFieldAlignmentCap: site.
u32 fieldAlignCapOf(FeOptions* o)
    {
    return layoutRow(o).fieldAlign();
    }

// The TAIL cap — what sizeof rounds up to: 2 on m68k (its C ABI), 8 everywhere
// else, including xt6502, which keeps the bug-015 pow2 rounding even though
// its fields pack.
u32 tailAlignCapOf(FeOptions* o)
    {
    return layoutRow(o).tailAlign();
    }

// -I paths first, then the platform's lib, then the generic one — a platform
// file of the same name has to win, which is the whole point of the order.
void resolveIncludePaths(FeOptions* o)
    {
    String* support = supportRoot(o);
    if (support == 0)
        return;
    String* plat = platformOf(o);
    // The target-table row's chain when the driver gave one (6502's is empty:
    // its layout names the platform); the reference reads the same field.
    TargetRow* row = o.targetRow();
    if (row != (TargetRow*)0 && row.supportChain().count() > (u32)0)
        {
        for (u32 i = (u32)0; i < row.supportChain().count(); i = i + (u32)1)
            addLibDir(o, support, (String*)row.supportChain().get(i));
        }
    else
    {
    // iOS: its own layer FIRST (support/ios/lib — the Platform.xc prelude and
    // whatever is iOS-shaped), then the arm64 tree it shares the ISA and
    // runtime with — the same platform-then-arch order win64/x86_64 use.
    if (o.libPlatform() != (String*)0 && o.libPlatform().hasPrefix(String.withCString("ios")))
        addLibDir(o, support, String.withCString("ios"));
    if (plat.equals(String.withCString("win64")))
        {
        addLibDir(o, support, String.withCString("win64"));
        // win64 shares the x86-64 native library tree — same ISA, same
        // libc-backed shape — with its own dir first for the overrides.
        addLibDir(o, support, String.withCString("x86_64"));
        }
    else
        {
        addLibDir(o, support, plat);
        }
    }
    addLibDir(o, support, String.withCString("generic"));
    addCryptoLibDir(o, support);
    // `#import <kernel32>` and friends. With a mingw sysroot present the
    // reference reads the real import libraries; without one — which is this
    // compiler's normal state, since the whole point is not to need a foreign
    // toolchain — the hand-written interfaces under win64/selfhost-iface are
    // what `Platform.xc` resolves against. Listed LAST so a real sysroot,
    // when there is one, still wins.
    if (plat.equals(String.withCString("win64")))
        {
        // The mingw sysroot's IMPORT LIBRARIES — libuser32.a, libcomdlg32.a,
        // libole32.a … — are what `#use <user32>` resolves to when a win64
        // toolchain is installed, and they are also what makes the link pull
        // in the real Windows API.
        //
        // This is a LIBRARY path, not an include path. The port had neither
        // half: no sysroot directory, and a resolver that only knew
        // .dylib/.so/.wasm, so `libcomdlg32.a` could not have been matched even
        // if the directory had been listed. Adding only the path was tried
        // first and made things WORSE — the three bundled stubs stopped
        // shadowing and nothing replaced them (bug 120).
        //
        // Stubs are searched only when there is NO sysroot, exactly as the
        // reference gates it. They are INCLUDE paths, and the source probe runs
        // before the library probe, so keeping both would let a stub shadow the
        // real import library: the program would compile and then fail to link
        // on an undefined symbol.
        String* mingw = win64SysLibDir();
        if (mingw != (String*)0)
            {
            o.libs().add((Object*)mingw);
            }
        else
            {
            String* sh = String.withCString(support.cString());
            sh.appendCString("/win64/selfhost-iface");
            if (Files.exists(sh))
                o.incs().add((Object*)sh);
            }
        }
    }

void addLibDir(FeOptions* o, String* support, String* plat)
    {
    String* d = String.withCString(support.cString());
    d.appendCString("/");
    d.append(plat);
    d.appendCString("/lib");
    // Once: lower() runs again when --par-style=auto imports the runtime.
    for (u32 i = (u32)0; i < o.incs().count(); i = i + (u32)1)
        if (((String*)o.incs().get(i)).equals(d))
            return;
    if (Files.exists(d))
        {
        o.incs().add((Object*)d);
        o.stdlibs().add((Object*)d);
        }
    }

// The Crypto framework's files the standard library compiles in (#1794:
// SHA-1, SHA-256, SHA-512, Ed25519, SecureRandom): an install's
// <support>/crypto/lib, else frameworks/crypto/lib beside the compiler in a
// source checkout. Only standard-library files search it. A program's own
// `#import "Sha256.xc"` finds generic/lib's file of that name instead, an
// error that says to use the framework.
void addCryptoLibDir(FeOptions* o, String* support)
    {
    String* d = String.withCString(support.cString());
    d.appendCString("/crypto/lib");
    if (!Files.exists(d))
        {
        d = String.withCString(support.cString());
        d.appendCString("/../../frameworks/crypto/lib");
        }
    for (u32 i = (u32)0; i < o.stdlibOnly().count(); i = i + (u32)1)
        if (((String*)o.stdlibOnly().get(i)).equals(d))
            return;
    if (Files.exists(d))
        o.stdlibOnly().add((Object*)d);
    }

// The par runtime is in this target's standard library.
// Whether the unit is parsed again with something more, which this sets on
// `o`; every start-again after the parse comes through here (#1880). Only a
// parse that SUCCEEDED starts again: the second pass's diagnostics replace
// the first's, so a failed parse that started again lost its errors (a par
// block without Par.xc built when the auto import found a loop). A new
// start-again goes below the gate. As the reference (wantsAnotherPass:).
bool wantsAnotherPass(Parser* parser, Node* program, FeOptions* o)
{
    if (program == (Node*)0 || parser.errors().count() != (u32)0)
        return false;
    // --par-style=auto found a loop to make a block of in a program that did
    // not import the par runtime: import it. Only then, so a program with
    // nothing to wrap does not pay for the runtime (3 s and 380 KB for a small
    // one), and only where the target has it.
    if (parser.parAutoWantsRuntime() && !o.parAutoImport() && !o.parAutoDemoted() && parRuntimeAvailable(o))
    {
        o.setParAutoImport(true);
        return true;
    }
    // A grid block that may be a matrix product: PAR_MATMUL 1, so the GPU
    // runtimes compile their tiled kernel in. A unit without one does not
    // pay for it.
    if (parser.parMatMulSeen() && !o.parMatmul())
    {
        o.setParMatmul(true);
        return true;
    }
    // A tensor type: its classes stand on TensorStorage.xc.
    if (parser.tensorNames().count() > (u32)0 && !o.tensorImport())
    {
        o.setTensorImport(true);
        return true;
    }
    // A secret: Memory.xc, for the wipes (#1605).
    if (parser.secretSeen() && !o.secretImport())
    {
        o.setSecretImport(true);
        return true;
    }
    return false;
}

bool parRuntimeAvailable(FeOptions* o)
    {
    for (u32 i = (u32)0; i < o.stdlibs().count(); i = i + (u32)1)
        {
        String* p = String.withCString(((String*)o.stdlibs().get(i)).cString());
        p.appendCString("/Par.xc");
        if (Files.exists(p))
            return true;
        }
    return false;
    }

// The support tree under `base`, in the three spellings an install and a
// source checkout use: `lib/xc` (an install), `xc` (Windows), `support` (the
// checkout). 0 when none of them is there.
String* probeRoot(String* base)
    {
    if (base == 0)
        return (String*)0;
    Array* spellings = new Array();
    spellings.add((Object*)String.withCString("/lib/xc"));
    spellings.add((Object*)String.withCString("/xc"));
    spellings.add((Object*)String.withCString("/support"));
    for (u32 i = (u32)0; i < spellings.count(); i = i + (u32)1)
        {
        String* c = String.withString(base);
        c.append((String*)spellings.get(i));
        if (Files.exists(c))
            return c;
        }
    return (String*)0;
    }

// A path from the environment or the command line, cleaned the way a Windows
// shell leaves it: surrounding whitespace, a pair of enclosing double quotes
// (`SET XCC_HOME="C:\xcc"` keeps them), and backslash separators. 0 when
// nothing is left.
String* sanitiseEnvPath(String* raw)
    {
    if (raw == 0)
        return (String*)0;
    String* s = raw.trimmed();
    if (s.byteLength() >= (u32)2 && s.byteAt((u32)0) == (u8)'"'
        && s.byteAt(s.byteLength() - (u32)1) == (u8)'"')
        s = s.substringBytes((u32)1, s.byteLength() - (u32)2);
    String* out = new String();
    for (u32 i = (u32)0; i < s.byteLength(); i = i + (u32)1)
        out.appendByte(s.byteAt(i) == (u8)'\\' ? (u8)'/' : s.byteAt(i));
    if (out.byteLength() == (u32)0)
        return (String*)0;
    return out;
    }

// `a/b/xcc` -> `a/b`, and "" for a bare name.
#if OS_windows
u32 GetModuleFileNameA(pointer module, u8* buf, u32 size);
#endif

// The compiler's own path. argv[0] is only what the caller typed: plain `xcc`
// when it came from PATH, which names no directory, so the search fell
// through to /opt/xcc. An install anywhere else (an archive unpacked in a
// home directory, as the downloads page says to) could not find its own
// library: on a Raspberry Pi 5, hello.xc failed with "searched:" and an
// empty list (#61). The OS says where the image is (GetModuleFileNameA,
// _NSGetExecutablePath, /proc/self/exe), and Bundle asks it.
String* selfPath(void)
    {
#if OS_windows
    u8 buf[1024];
    u32 n = GetModuleFileNameA((pointer)0, &buf[0], (u32)1024);
    if (n > (u32)0 && n < (u32)1024)
        return String.withBytes(&buf[0], n);
#endif
    String* exe = Bundle.executablePath();
    if (exe != 0 && exe.byteLength() > (u32)0)
        return exe;
    return Process.argument((u32)0);
    }

String* dirOf(String* path)
    {
    if (path == 0)
        return (String*)0;
    u32 cut = (u32)0;
    bool sawSlash = false;
    // `\` too: on Windows argv[0] is C:\...\xcc.exe, and with only `/` it had no
    // directory, so the compiler never looked beside itself (bug 603).
    for (u32 i = (u32)0; i < path.byteLength(); i = i + (u32)1)
        if (path.byteAt(i) == (u8)'/' || path.byteAt(i) == (u8)'\\')
            {
            cut = i;
            sawSlash = true;
            }
    if (!sawSlash)
        return (String*)0;
    return path.substringBytes((u32)0, cut);
    }

// Where the library lives.
//
// The BINARY-RELATIVE step is the one that matters, and it was missing: an
// installed compiler has to find its own libraries with no flag and no
// environment, and this searched only `./support` and two pre-0.4 paths that no
// install has used since 0.3. So `/opt/xcc/0.5/bin/xcc hello.xc` failed on
// every target while the same binary worked from the build tree with `-H`.
//
// `-H` names a ROOT, not a support directory: it is probed for the same three
// spellings, so `-H /opt/xcc/0.5` and `-H .` both work. Appending `/support`
// unconditionally is why `-H /opt/xcc/0.5/lib/xc` also failed.
//
// The versioned fallback comes from the VERSION file through -DXCC_VERSION, as
// xcc.xc's --version line does. It was a literal "/opt/xcc/0.6", so a 0.61
// compiler run outside an install read 0.6's libraries.
#ifndef XCC_VERSION
#define XCC_VERSION "unversioned"
#endif
String* supportRoot(FeOptions* o)
    {
    if (o.home() != 0)
        {
        String* r = probeRoot(o.home());
        if (r != 0)
            return r;
        // An explicit -H that names the support directory ITSELF still works.
        if (Files.exists(o.home()))
            return o.home();
        return (String*)0;
        }
    Array* bases = new Array();
    // $XCC_HOME, then the older $XTC_HOME: an explicit choice of root, so
    // they come before anything the compiler would find for itself.
    String* xccHome = sanitiseEnvPath(Platform.env(String.withCString("XCC_HOME")));
    if (xccHome != 0)
        bases.add((Object*)xccHome);
    String* xtcHome = sanitiseEnvPath(Platform.env(String.withCString("XTC_HOME")));
    if (xtcHome != 0)
        bases.add((Object*)xtcHome);
    // Beside the binary, then one level up — `<bin>/../lib/xc` is the install.
    String* self = selfPath();
    String* bin = dirOf(self);
    if (bin != 0)
        {
        bases.add((Object*)bin);
        String* up = dirOf(bin);
        if (up != 0)
            {
            bases.add((Object*)up);
            // Two up: an in-tree build lives at compiler/bin/<plat>/, and its
            // support tree is compiler/support. Without this, the in-tree
            // compiler run from anywhere but compiler/ fell through to the
            // INSTALLED tree, libraries and all (bug 593). An install still
            // stops one level up, at <root>/lib/xc.
            String* up2 = dirOf(up);
            if (up2 != 0)
                bases.add((Object*)up2);
            }
        }
    bases.add((Object*)String.withCString("."));
    // A per-user tree, after the working directory and before the system ones.
    String* userHome = Platform.home();
    if (userHome != 0 && userHome.byteLength() > (u32)0)
        {
        bases.add((Object*)String.withString(userHome).appending(String.withCString("/xcc")));
        bases.add((Object*)String.withString(userHome).appending(String.withCString("/xtc")));
        }
    bases.add((Object*)String.withCString("/opt/xcc/" XCC_VERSION));
    bases.add((Object*)String.withCString("/opt/xcc"));
    bases.add((Object*)String.withCString("/usr/local/xcc"));
    bases.add((Object*)String.withCString("/usr/local/xtc"));
    bases.add((Object*)String.withCString("/opt/xtc"));
    for (u32 i = (u32)0; i < bases.count(); i = i + (u32)1)
        {
        String* r = probeRoot((String*)bases.get(i));
        if (r != 0)
            return r;
        }
    return (String*)0;
    }

// ── Standard-library state across a library boundary ───────────────────
// A library EXPORTS the state of the standard-library files it was built with
// (each top-level global, each class's static data block and its once-flag);
// a program or library importing one built from the same sources BINDS to it:
// those symbols become externs, and the first such library's copy is the
// process's one. Without this each image had its own RunLoop.main(), so posts
// from a program never reached a library's loop. As the reference's
// shareStdlibStateIn: in XTCompilerDriver.m.

// Where `#import <name>` finds a standard-library file, or null.
String* stdlibPathOf(String* name, Array* dirs)
    {
    for (u32 i = (u32)0; i < dirs.count(); i = i + (u32)1)
        {
        String* p = String.withString((String*)dirs.get(i));
        p.appendCString("/");
        p.append(name);
        if (Files.exists(p))
            return p;
        }
    return (String*)0;
    }

// FNV-1a, 64 bits, over each name (sorted, each once) and its file's bytes,
// each followed by a NUL; 16 hex digits. The reference computes the same. Once
// each: a client's prelude list holds the stdImports it imported for a
// library, and the library's does not.
u64 fnvByte(u64 h, u8 b)
    {
    return (h ^ (u64)b) * (u64)$100000001B3;
    }
// The imports, each library whose standard-library state is another's
// (`"stdState": "@<file>"`) preceded by that owner, found beside it, when the
// program does not import it already: the state is then bound to the owner,
// which is linked like any import. A client of the second library of a chain
// kept its own copy of RunLoop.main() and the like before. As the reference.
Array* importsWithStateOwners(Array* imports)
{
    Array* out = new Array();
    for (u32 i = (u32)0; i < imports.count(); i = i + (u32)1)
        {
        String* p = (String*)imports.get(i);
        if (!p.hasPrefix(String.withCString("framework:")))
            {
            String* st = IfaceImport.stdStateOf(p);
            if (st != (String*)0 && st.hasPrefix(String.withCString("@")) && st.byteLength() > (u32)1)
                {
                String* owner = p.deletingLastPathComponent();
                if (owner.byteLength() > (u32)0)
                    owner.appendCString("/");
                owner.append(stdStateOwnerOf(st));
                if (!importsHas(imports, owner) && !importsHas(out, owner) && Files.exists(owner))
                    out.add((Object*)owner);
                }
            }
        if (!importsHas(out, p))
            out.add((Object*)p);
        }
    return out;
}

// The owner a `"stdState": "@<owner>[:<hash>]"` names (#1649: the hash is of
// the library's own standard-library files).
String* stdStateOwnerOf(String* st)
{
    String* o = st.substringFromByte((u32)1);
    u32 colon = o.byteLength();
    while (colon > (u32)0 && o.byteAt(colon - (u32)1) != (u8)':')
        colon = colon - (u32)1;
    return colon == (u32)0 ? o : o.substringBytes((u32)0, colon - (u32)1);
}

// The standard-library files a library was built with beyond those its owner's
// state covers (#1649), in the library's order.
Array* stdOwnNames(Array* imports, Set* ownerNames)
{
    Array* out = new Array();
    for (u32 i = (u32)0; i < imports.count(); i = i + (u32)1)
        if (!ownerNames.contains((Hashable*)imports.get(i)))
            out.add(imports.get(i));
    return out;
}

bool importsHas(Array* a, String* p)
{
    for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
        if (((String*)a.get(i)).equals(p))
            return true;
    return false;
}

String* stdStateHashOf(Array* names, Array* dirs)
    {
    Set* seen = new Set();
    Array* sorted = new Array();
    for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
        if (!seen.contains((Hashable*)names.get(i)))
            {
            seen.add((Hashable*)names.get(i));
            sorted.add(names.get(i));
            }
    sorted.sort();
    u64 h = (u64)$CBF29CE484222325;
    for (u32 i = (u32)0; i < sorted.count(); i = i + (u32)1)
        {
        String* n = (String*)sorted.get(i);
        for (u32 k = (u32)0; k < n.byteLength(); k = k + (u32)1)
            h = fnvByte(h, n.byteAt(k));
        h = fnvByte(h, (u8)0);
        String* p = stdlibPathOf(n, dirs);
        Data* d = p == (String*)0 ? (Data*)0 : Files.readData(p);
        for (u32 k = (u32)0; d != (Data*)0 && k < d.length(); k = k + (u32)1)
            h = fnvByte(h, d.byteAt(k));
        h = fnvByte(h, (u8)0);
        }
    String* out = String.withCString("");
    u8* digits = "0123456789abcdef";
    for (i32 sh = (i32)60; sh >= (i32)0; sh = sh - (i32)4)
        out.appendByte(digits[(u32)((h >> (u64)sh) & (u64)$F)]);
    return out;
    }

// A library's own declarations from the standard-library files it provides,
// name -> file (#1674): its classes, protocols, functions, structs, typedefs
// and enums, by the file each was declared in. (Its globals are no client's
// declarations.)
// libRuntimeSupport's (`withFunctions` false, #566) leaves its free
// functions out: they stay in every client's scope, as the compiler calls
// some of them itself (parRegisterGlobals, from a C program's stub too),
// and a program's own functions do not clash with them as its classes do.
// `privateDirs` (--private, #1728): a declaration from a file under one is
// the library's own too, `<private>`.
Map* stdDeclFiles(Node* program, Preprocessor* pp, bool withFunctions, Array* privateDirs)
{
    Map* out = new Map();
    for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
        Node* d = program.kid(i);
        if (d == (Node*)0 || d.hasFlag((u32)NF_EXTERNAL) || d.name() == (String*)0) continue;
        u16 k = d.kind();
        if (k != (u16)nkClassDecl && k != (u16)nkProtocolDecl && k != (u16)nkFunctionDecl
            && k != (u16)nkStructDecl && k != (u16)nkTypedefDecl && k != (u16)nkEnumDecl) continue;
        if (k == (u16)nkClassDecl && d.category() != (String*)0) continue;
        // A C prototype (libRuntimeSupport's, #566) is declared by several
        // files alike (memchr by Files.xc and Socket.xc): it stays in scope.
        if (k == (u16)nkFunctionDecl && (!withFunctions || !IfaceWrite.hasBody(d))) continue;
        String* f = pp.runtimeFileName(d.file());
        // …or from a file under a --private directory (#1728).
        if (f == (String*)0 && privateDirs.count() > (u32)0 && d.file() != (String*)0)
            {
            String* abs = Preprocessor.canonPath(Preprocessor.absPath(d.file()));
            for (u32 p = (u32)0; p < privateDirs.count() && f == (String*)0; p = p + (u32)1)
                {
                String* pre = Preprocessor.canonPath(Preprocessor.absPath((String*)privateDirs.get(p)));
                pre.appendCString("/");
                if (abs.hasPrefix(pre))
                    f = String.withCString("<private>");
                }
            }
        if (f != (String*)0 && out.get((Hashable*)d.name()) == (Object*)0)
            out.set((Hashable*)d.name(), (Object*)f);
    }
    return out;
}

// libRuntime's files for plugin hosts and their plugins (#1853): the classes
// and protocols they declare, and the block types they alone use (`blkFirst`:
// each block base class's first-naming file), sorted.
Array* sharedClasses(Node* program, Preprocessor* pp, Map* blkFirst)
{
    Set* seen = new Set();
    Array* bk = blkFirst == (Map*)0 ? new Array() : blkFirst.allKeys();
    for (u32 i = (u32)0; i < bk.count(); i = i + (u32)1)
        if (pp.sharedFileName((String*)blkFirst.get((Hashable*)bk.get(i))) != (String*)0)
            seen.add((Hashable*)bk.get(i));
    for (u32 i = (u32)0; program != (Node*)0 && i < program.kidCount(); i = i + (u32)1) {
        Node* d = program.kid(i);
        if (d == (Node*)0 || d.hasFlag((u32)NF_EXTERNAL) || d.name() == (String*)0) continue;
        u16 k = d.kind();
        if (k != (u16)nkClassDecl && k != (u16)nkProtocolDecl) continue;
        if (k == (u16)nkClassDecl && d.category() != (String*)0) continue;
        if (pp.sharedFileName(d.file()) != (String*)0)
            seen.add((Hashable*)d.name());
    }
    Array* out = seen.allObjects();
    out.sort();
    return out;
}

// Each named standard-library file's hash alone (stdStateHashOf of one name),
// which a library's interface records as `stdHashes`, so a client built from
// other sources can name the files that differ.
Map* stdFileHashes(Array* names, Array* dirs)
    {
    Map* out = new Map();
    for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
        {
        Array* one = new Array();
        one.add(names.get(i));
        out.set((Hashable*)names.get(i), (Object*)stdStateHashOf(one, dirs));
        }
    return out;
    }

// A standard-library file's record as a library's `bindable` holds it
// ({classes, protocols}), less what is not its ABI: the flags that say how a
// module uses a class (`instantiated`, `dealloc`), as a client's use differs
// from the library's, the parameters' names, and the full spellings of typed
// collections (#1668), erased at run time and pruned differently in a
// library's interface and a client's own record. For comparing (#1762).
JsonVal* stdRecordAbi(JsonVal* rec)
    {
    u8* lists[2] = { "classes", "protocols" };
    for (u32 l = (u32)0; rec != (JsonVal*)0 && l < (u32)2; l = l + (u32)1)
        {
        JsonVal* cs = rec.member(lists[l]);
        for (u32 i = (u32)0; cs != (JsonVal*)0 && i < cs.count(); i = i + (u32)1)
            {
            cs.at(i).removeMember("instantiated");
            cs.at(i).removeMember("dealloc");
            JsonVal* ivs = cs.at(i).member("ivars");
            for (u32 k = (u32)0; ivs != (JsonVal*)0 && k < ivs.count(); k = k + (u32)1)
                ivs.at(k).removeMember("generic");
            JsonVal* ms = cs.at(i).member("methods");
            for (u32 k = (u32)0; ms != (JsonVal*)0 && k < ms.count(); k = k + (u32)1)
                {
                ms.at(k).removeMember("genericReturns");
                JsonVal* ps = ms.at(k).member("params");
                for (u32 j = (u32)0; ps != (JsonVal*)0 && j < ps.count(); j = j + (u32)1)
                    {
                    ps.at(j).removeMember("name");
                    ps.at(j).removeMember("generic");
                    }
                }
            }
        }
    return rec;
    }

// The classes and protocols a standard-library file (by name) declares in
// this program, as a library's `bindable` holds them, less the usage flags:
// what is compared before the library's copy of the file is bound (#1762).
JsonVal* stdFileRecord(Node* program, String* name)
    {
    String* cs = new String();
    String* ps = new String();
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        bool proto = d.kind() == (u16)nkProtocolDecl;
        if ((d.kind() != (u16)nkClassDecl && !proto) || d.file() == (String*)0 || d.name() == (String*)0)
            continue;
        if (d.name().indexOfByte((u8)'$') != (u32)$FFFFFFFF || !d.file().lastPathComponent().equals(name))
            continue;
        String* s = proto ? ps : cs;
        if (s.byteLength() > (u32)0)
            s.appendCString(", ");
        IfaceWrite.classDecl(s, d, !proto);
        }
    String* j = String.withCString("{\"classes\": [");
    j.append(cs);
    j.appendCString("], \"protocols\": [");
    j.append(ps);
    j.appendCString("]}");
    return stdRecordAbi(JsonParser.parse(j));
    }

String* stdJson(JsonVal* v)
    {
    String* out = new String();
    if (v != (JsonVal*)0)
        v.write(out);
    return out;
    }

// The record named `name` in a list of class or protocol records; 0 if none.
JsonVal* stdRecordNamed(JsonVal* list, String* name)
    {
    for (u32 j = (u32)0; list != (JsonVal*)0 && j < list.count(); j = j + (u32)1)
        if (list.at(j).memberStr("name").equals(name))
            return list.at(j);
    return (JsonVal*)0;
    }

// The first way two lists of method records differ, for `what` (`Map`, or
// `protocol Logger`); 0 if they agree.
String* stdMethodsDiff(JsonVal* mm, JsonVal* tm, String* what, String* lib, String* mineName)
    {
    u32 mc = mm == (JsonVal*)0 ? (u32)0 : mm.count();
    u32 tc = tm == (JsonVal*)0 ? (u32)0 : tm.count();
    for (u32 k = (u32)0; k < mc || k < tc; k = k + (u32)1)
        {
        if (k >= mc)
            return String.withFormat("%s's %s.%s is not in %s's", lib.cString(), what.cString(),
                                     tm.at(k).memberStr("name").cString(), mineName.cString());
        String* mn = mm.at(k).memberStr("name");
        if (k >= tc)
            return String.withFormat("%s.%s is not in %s's", what.cString(), mn.cString(), lib.cString());
        if (stdJson(mm.at(k)).equals(stdJson(tm.at(k))))
            continue;
        if (mn.equals(tm.at(k).memberStr("name")))
            return String.withFormat("%s.%s's signature differs from %s's", what.cString(), mn.cString(), lib.cString());
        return String.withFormat("%s's methods differ from %s's at %s.%s", what.cString(), lib.cString(),
                                 what.cString(), mn.cString());
        }
    return (String*)0;
    }

// The first way one copy's declarations of a file (this program's, or the
// library `mineName` names) differ from a library's (`lib`), both as stdFileRecord gives them: which class or
// protocol, and its fields, its parent and protocols, or which method. For
// the refusal's message.
String* stdRecordDiff(JsonVal* mine, JsonVal* theirs, String* lib, String* mineName)
    {
    u8* lists[2] = { "classes", "protocols" };
    for (u32 l = (u32)0; l < (u32)2; l = l + (u32)1)
        {
        bool proto = l == (u32)1;
        JsonVal* ml = mine.member(lists[l]);
        JsonVal* tl = theirs.member(lists[l]);
        for (u32 i = (u32)0; ml != (JsonVal*)0 && i < ml.count(); i = i + (u32)1)
            {
            JsonVal* c = ml.at(i);
            String* cn = c.memberStr("name");
            String* what = proto ? String.withFormat("protocol %s", cn.cString()) : cn;
            JsonVal* t = stdRecordNamed(tl, cn);
            if (t == (JsonVal*)0)
                return String.withFormat("%s is not in %s's", what.cString(), lib.cString());
            if (!stdJson(c.member("ivars")).equals(stdJson(t.member("ivars"))))
                return String.withFormat("%s's fields differ from %s's", what.cString(), lib.cString());
            if (!stdJson(c.member("parent")).equals(stdJson(t.member("parent")))
                || !stdJson(c.member("protocols")).equals(stdJson(t.member("protocols"))))
                return String.withFormat("%s's parent or protocols differ from %s's", what.cString(), lib.cString());
            String* md = stdMethodsDiff(c.member("methods"), t.member("methods"), what, lib, mineName);
            if (md != (String*)0)
                return md;
            if (!stdJson(c).equals(stdJson(t)))
                return String.withFormat("%s differs from %s's", what.cString(), lib.cString());
            }
        for (u32 j = (u32)0; tl != (JsonVal*)0 && j < tl.count(); j = j + (u32)1)
            {
            String* tn = tl.at(j).memberStr("name");
            if (stdRecordNamed(ml, tn) == (JsonVal*)0)
                return String.withFormat("%s's %s%s is not in %s's", lib.cString(),
                                         proto ? "protocol " : "", tn.cString(), mineName.cString());
            }
        }
    return String.withFormat("its declarations differ from %s's", lib.cString());
    }

// A library built from other sources of some of the standard-library files a
// program shares with it (`names`): each such file is bound to the library's
// copy when this program's classes and protocols of it agree with the
// library's in all but method bodies, and the library's classes of it go in
// `bindOut` (class name -> its record). Otherwise, or when the library records
// no hashes or no bindable files (an older xcc built it), the refusal, naming
// the file and what differs. 0 when every file binds (#1762).
// A file whose declarations differ goes in `takeOut` instead, when the library
// records all it declares (`bindableDecls`): the unit then takes it from the
// library, as a provided file. Refused still when the program must compile
// the file from source (Preprocessor.keepAsSource: a GPU kernel inlines
// ParSoftFloat.xc's bodies); and the files the unit already takes are skipped.
String* stdBindOrRefuse(String* lib, Array* names, Array* dirs, Node* program, Map* bindOut,
                        Array* takeOut, FeOptions* o)
    {
    JsonVal* hashes = IfaceImport.stdHashesOf(lib);
    JsonVal* bind = IfaceImport.bindableOf(lib);
    if (hashes == (JsonVal*)0 || bind == (JsonVal*)0)
        return stdSourcesRefusal(lib, names, dirs);
    JsonVal* decls = IfaceImport.bindableDeclsOf(lib);
    String* ln = lib.lastPathComponent();
    Set* seen = new Set();
    Map* binds = new Map();
    Array* taken = (Array*)o.takenStd().get((Hashable*)ln);
    for (u32 k = (u32)0; taken != (Array*)0 && k < taken.count(); k = k + (u32)1)
        seen.add((Hashable*)taken.get(k));
    for (u32 i = (u32)0; i < names.count(); i = i + (u32)1)
        {
        String* n = (String*)names.get(i);
        if (seen.contains((Hashable*)n))
            continue;
        seen.add((Hashable*)n);
        Array* one = new Array();
        one.add((Object*)n);
        JsonVal* h = hashes.member(n.cString());
        if (h != (JsonVal*)0 && h.asStr() != (String*)0 && h.asStr().equals(stdStateHashOf(one, dirs)))
            continue;
        JsonVal* theirs = bind.member(n.cString());
        String* why = (String*)0;
        if (h == (JsonVal*)0 || theirs == (JsonVal*)0)
            why = String.withFormat("%s cannot share its %s", ln.cString(), n.cString());
        else
            {
            // The usage flags are taken from a copy: the library's are what
            // the bound classes then carry.
            JsonVal* mine = stdFileRecord(program, n);
            JsonVal* abi = stdRecordAbi(JsonParser.parse(stdJson(theirs)));
            if (!stdJson(mine).equals(stdJson(abi)))
                {
                why = stdRecordDiff(mine, abi, ln, String.withCString("this program"));
                if (!Preprocessor.keepAsSource(n) && decls != (JsonVal*)0 && decls.member(n.cString()) != (JsonVal*)0)
                    {
                    takeOut.add((Object*)n);
                    continue;
                    }
                }
            }
        if (why != (String*)0)
            return String.withFormat("xcc: error: %s was built from a different %s than this xcc's, and %s, "
                                     "so a program cannot use it: rebuild it with this xcc\n",
                                     ln.cString(), n.cString(), why.cString());
        JsonVal* cs = theirs.member("classes");
        for (u32 k = (u32)0; cs != (JsonVal*)0 && k < cs.count(); k = k + (u32)1)
            binds.set((Hashable*)cs.at(k).memberStr("name"), (Object*)cs.at(k));
        }
    Array* b = binds.allKeys();
    for (u32 i = (u32)0; i < b.count(); i = i + (u32)1)
        bindOut.set((Hashable*)b.get(i), binds.get((Hashable*)b.get(i)));
    return (String*)0;
    }

// Two libraries built independently that both carry a standard-library file
// (`win`, the one the program binds to, and `other`): the first file they
// record with different sources whose declarations differ in more than
// bodies, as the refusal; 0 when there is none, or when either library
// records no `bindable` (an older xcc built it), as before (#1696).
String* stdLibsRefusal(String* win, String* other)
    {
    JsonVal* wh = IfaceImport.stdHashesOf(win);
    JsonVal* oh = IfaceImport.stdHashesOf(other);
    JsonVal* wb = IfaceImport.bindableOf(win);
    JsonVal* ob = IfaceImport.bindableOf(other);
    if (wh == (JsonVal*)0 || oh == (JsonVal*)0 || wb == (JsonVal*)0 || ob == (JsonVal*)0)
        return (String*)0;
    String* wn = win.lastPathComponent();
    String* on = other.lastPathComponent();
    Array* files = ob.keys();
    files.sort();
    for (u32 i = (u32)0; i < files.count(); i = i + (u32)1)
        {
        String* n = (String*)files.get(i);
        JsonVal* wr = wb.member(n.cString());
        if (wr == (JsonVal*)0)
            continue;
        JsonVal* h1 = wh.member(n.cString());
        JsonVal* h2 = oh.member(n.cString());
        if (h1 != (JsonVal*)0 && h2 != (JsonVal*)0 && h1.asStr() != (String*)0 && h2.asStr() != (String*)0
            && h1.asStr().equals(h2.asStr()))
            continue;
        JsonVal* mine = stdRecordAbi(JsonParser.parse(stdJson(ob.member(n.cString()))));
        JsonVal* abi = stdRecordAbi(JsonParser.parse(stdJson(wr)));
        if (stdJson(mine).equals(stdJson(abi)))
            continue;
        String* why = stdRecordDiff(mine, abi, wn, on);
        return String.withFormat("xcc: error: %s and %s were built from different %s, and %s, so a program "
                                 "cannot link both: rebuild them with the same xcc\n",
                                 on.cString(), wn.cString(), n.cString(), why.cString());
        }
    return (String*)0;
    }

// The classes of the standard-library files bound to a library's copy
// (#1762), by name to the library's record of each, become imported classes
// as an interface's are: no body of theirs is compiled here, a call goes to
// the library's, and they carry the library's `instantiated` and `dealloc`.
// On wasm32 they are imports from the library's package.
void bindStdClasses(Node* program, Map* recs, String* pkg)
    {
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        if (d.kind() != (u16)nkClassDecl || d.name() == (String*)0)
            continue;
        JsonVal* rec = (JsonVal*)recs.get((Hashable*)d.name());
        if (rec == (JsonVal*)0)
            continue;
        d.addFlag((u32)NF_EXTERNAL);
        if (pkg != (String*)0)
            d.setPkg(pkg);
        if (rec.memberBool("instantiated"))
            d.setUsedByNew();
        if (rec.memberBool("dealloc"))
            d.setHasDealloc();
        for (u32 k = (u32)0; k < d.kidCount(); k = k + (u32)1)
            {
            Node* m = d.kid(k);
            if (m.kind() != (u16)nkMethodDecl)
                continue;
            for (u32 j = m.kidCount(); j > (u32)0; j = j - (u32)1)
                if (m.kid(j - (u32)1).kind() == (u16)nkBlock)
                    m.dropKid(j - (u32)1);
            }
        }
    }

// The refusal of a library built from other standard-library sources than
// this compiler's (names: the files whose state the program would share),
// naming the files that differ when its interface records their hashes.
String* stdSourcesRefusal(String* lib, Array* names, Array* dirs)
    {
    Array* differ = new Array();
    JsonVal* theirs = IfaceImport.stdHashesOf(lib);
    Set* seen = new Set();
    for (u32 i = (u32)0; theirs != (JsonVal*)0 && i < names.count(); i = i + (u32)1)
        {
        String* n = (String*)names.get(i);
        if (seen.contains((Hashable*)n))
            continue;
        seen.add((Hashable*)n);
        Array* one = new Array();
        one.add((Object*)n);
        JsonVal* h = theirs.member(n.cString());
        if (h == (JsonVal*)0 || h.asStr() == (String*)0 || !h.asStr().equals(stdStateHashOf(one, dirs)))
            differ.add((Object*)n);
        }
    differ.sort();
    String* m = String.withCString("xcc: error: ");
    m.append(lib.lastPathComponent());
    if (differ.count() == (u32)0)
        m.appendCString(" was built from other standard-library sources than this xcc's");
    else
        {
        m.appendCString(" was built from a different ");
        for (u32 i = (u32)0; i < differ.count(); i = i + (u32)1)
            {
            if (i > (u32)0)
                m.appendCString(i + (u32)1 == differ.count() ? " and " : ", ");
            m.append((String*)differ.get(i));
            }
        m.appendCString(" than this xcc's");
        }
    m.appendCString(", so a program cannot share its standard-library state: rebuild it with this xcc\n");
    return m;
    }

// The names of the state a set of files declares (by #line spelling).
Set* stdStateNames(Node* program, Set* files)
    {
    Set* out = new Set();
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        String* f = d.file();
        if (f == (String*)0 || !files.contains((Hashable*)f))
            continue;
        if (d.kind() == (u16)nkVariableDecl)
            out.add((Hashable*)d.name());
        else if (d.kind() == (u16)nkClassDecl)
            {
            String* sd = String.withCString("__sdata_");
            sd.append(d.name());
            out.add((Hashable*)sd);
            String* si = String.withCString("__sinit_");
            si.append(d.name());
            out.add((Hashable*)si);
            // …and each static ivar's global (`__sivar_<Class>_<ivar>`), the
            // class's state as much as its static data: it was not bound, so
            // a CoderDeflate method on one side filled tables that the other
            // side's methods, reached through the shared vtable, never saw
            // (#1695). Not an instantiation's, as for the vtable below.
            if (d.name().indexOfByte((u8)'$') == (u32)$FFFFFFFF)
                for (u32 k = (u32)0; k < d.kidCount(); k = k + (u32)1)
                    {
                    Node* iv = d.kid(k);
                    if (iv.kind() != (u16)nkVariableDecl || !iv.hasFlag((u32)NF_STATIC))
                        continue;
                    String* sv = String.withCString("__sivar_");
                    sv.append(d.name());
                    sv.appendByte((u8)'_');
                    sv.append(iv.name());
                    out.add((Hashable*)sv);
                    }
            // …and its vtable (2026-11-03): an object one side made is the
            // other's class too, or a checked downcast of a String the
            // library returned missed (the vtables were two). The slots
            // agree already: a client adopts the library's numbering.
            // Not an instantiation (`Blk$u32$u32`): each image makes the ones
            // it uses, so the library has only its own.
            if (d.name().indexOfByte((u8)'$') == (u32)$FFFFFFFF)
                {
                String* vt = String.withString(d.name());
                vt.appendCString("$vtbl");
                out.add((Hashable*)vt);
                }
            }
        }
    return out;
    }

// The mingw sysroot's import-library directory, or 0 when no win64 toolchain
// is installed. ONE definition: it decides both where `#use <user32>` looks and
// which resolved files are ambient system libraries, and those two answers have
// to agree or a library resolves and is then refused.
String* win64SysLibDir(void)
    {
    String* tcRoot = Platform.env(String.withCString("XTC_WIN64_TOOLCHAIN"));
    if (tcRoot == (String*)0 || tcRoot.byteLength() == (u32)0)
        tcRoot = String.withCString("/opt/clang/win64");
    String* d = String.withString(tcRoot);
    d.appendCString("/x86_64-w64-mingw32/lib");
    return Files.exists(d) ? d : (String*)0;
    }

// The Apple SDK `#import <Framework>` checks against, as the driver finds it
// for the link: $SDKROOT, else Xcode's, else the Command Line Tools'. 0 when
// there is none; the frameworks of the machine itself are checked then.
String* appleSdkFor(FeOptions* o)
    {
    Array* roots = new Array();
    String* env = Platform.env(String.withCString("SDKROOT"));
    if (env != 0 && env.byteLength() > (u32)0)
        roots.add((Object*)env);
    // iOS is the arm64 TARGET with the ios / ios-sim platform layer: the SDK
    // follows the platform. Keyed on the target alone it was the macOS SDK,
    // which has no UIKit, so `#import <UIKit>` failed unless $SDKROOT named
    // the iOS one.
    String* t = o.libPlatform() != (String*)0 ? o.libPlatform() : o.target();
    if (t.equals(String.withCString("ios")))
        roots.add((Object*)String.withCString("/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"));
    else if (t.equals(String.withCString("ios-sim")))
        roots.add((Object*)String.withCString("/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"));
    else
        {
        roots.add((Object*)String.withCString("/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"));
        roots.add((Object*)String.withCString("/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"));
        }
    for (u32 i = (u32)0; i < roots.count(); i = i + (u32)1)
        {
        String* lib = String.withString((String*)roots.get(i));
        lib.appendCString("/usr/lib");
        if (Files.exists(lib))
            return (String*)roots.get(i);
        }
    return (String*)0;
    }

// The `stdImports` of a library the preprocessor has just recorded (bug 637).
i64 ifaceUnreadableOf(String* lib)
{
    return IfaceImport.unreadableVersion(lib);
}

Array* stdImportsOfLibrary(String* lib)
    {
    return IfaceImport.stdImportsOf(lib);
    }

// …and its own #defines.
Array* definesOfLibrary(String* lib)
    {
    return IfaceImport.definesOf(lib);
    }

// …and its standard-library state (`stdState`), or null.
String* stdStateOfLibrary(String* lib)
    {
    return IfaceImport.stdStateOf(lib);
    }

// …and the standard-library files it provides (libRuntime).
Array* providesOfLibrary(String* lib)
    {
    return IfaceImport.providesOf(lib);
    }

Preprocessor* buildPP(FeOptions* o)
    {
    Preprocessor* pp = new Preprocessor();
    predefine(pp, o);
    if (o.parAutoImport())
        pp.setAutoImport(String.withCString("Par.xc"));
    // Tensor types are views of a TensorStorage: imported once the parse finds
    // one (see after the parse).
    if (o.tensorImport())
        pp.addAutoImport(String.withCString("TensorStorage.xc"));
    // …and Tensor.xc for a Python module's shims, which take and give tensors
    // through DLPack (#774).
    if (o.tensorImport() && o.emitPython())
        pp.addAutoImport(String.withCString("Tensor.xc"));
    // …and Par.xc where they adopt tensors in CUDA memory (ParCuda).
    if (o.tensorImport() && o.emitPython() && pyCuda(o))
        pp.addAutoImport(String.withCString("Par.xc"));
    // A secret's wipes call Memory.wipe (#1605): imported once the parse finds
    // one. As the reference.
    if (o.secretImport())
        {
        pp.addAutoImport(String.withCString("Memory.xc"));
        pp.addAutoImport(String.withCString("Data.xc"));     // _xtSecretMarkObject
        }
    // The kernels of tensor expressions run on TensorPar.xc (and Par.xc).
    if (o.tensorKernels() != (Array*)0 && o.tensorKernels().count() > 0)
        pp.addAutoImport(String.withCString("TensorPar.xc"));
    if (o.packRoutines() != (u32)0)
        pp.setTailImport(Preprocessor.packTailImport(o.packRoutines()));
    // The class-array arena of the rows whose retain and release are runtime
    // calls (#636): an element of an array of instances finds its array there.
    if (o.classArenaImport())
        pp.addAutoImport(String.withCString("ClassArena.xc"));
    // Checked subscripts take their checks from Checked.xc: everywhere under
    // -fbounds-check=light, and under -fbounds-check wherever the row has no
    // checked runtime (macOS and iOS link rt-checked's backtracing reporter).
    if (o.boundsCheck() && (!o.boundsReport() || o.targetRow() == (TargetRow*)0
                            || o.targetRow().checkedRuntime().byteLength() == (u32)0))
        pp.addAutoImport(String.withCString("Checked.xc"));
    // The vtable check (#34), in both modes, on the 64-bit rows (the compact
    // objects ones), whose images describe their class tables' range.
    if (o.boundsCheck() && o.targetRow() != (TargetRow*)0 && o.targetRow().compactObjects())
        pp.addAutoImport(String.withCString("CheckedVtbl.xc"));
    // `#package` is wasm32-only and the preprocessor has to be able to say so.
    pp.setArch(platformOf(o));
    // iOS and Android are the arm64 back end, each with its own libraries.
    // The row's platform layer when the driver gave one (the target table).
    String* plat = o.targetRow() != (TargetRow*)0 ? o.targetRow().platformLayer() : o.libPlatform();
    if (plat != (String*)0 && (plat.equals(String.withCString("ios")) || plat.equals(String.withCString("ios-sim"))
                               || plat.equals(String.withCString("android")) || plat.equals(String.withCString("linux-arm64"))))
        pp.setPlatformDir(plat);
    if (o.targetRow() != (TargetRow*)0)
        pp.setLibExts(o.targetRow().libExts());
    for (u32 i = (u32)0; i < o.incs().count(); i = i + (u32)1)
        pp.addIncludePath((String*)o.incs().get(i));
    for (u32 i = (u32)0; i < o.libs().count(); i = i + (u32)1)
        pp.addLibraryPath((String*)o.libs().get(i));
    // The standard library, and how to read a library's own stdlib list
    // (bug 637): the interface treats both as ambient, like the prelude.
    // The Crypto framework's files the standard library compiles in come
    // first among its dirs: a name in them is the file itself, and the same
    // name in generic/lib only the error a program's own import meets.
    for (u32 i = (u32)0; i < o.stdlibOnly().count(); i = i + (u32)1)
        {
        pp.addStdlibDir((String*)o.stdlibOnly().get(i));
        pp.addStdlibOnlyPath((String*)o.stdlibOnly().get(i));
        }
    for (u32 i = (u32)0; i < o.stdlibs().count(); i = i + (u32)1)
        pp.addStdlibDir((String*)o.stdlibs().get(i));
    pp.setStdImportsReader(&stdImportsOfLibrary);
    IfaceImport.setNeedsV2(o.targetRow() != (TargetRow*)0 && o.targetRow().compactObjects());
    // The provided standard-library files this unit imports, as it reads
    // them: a library's interface shows their declarations alone of those
    // files' (#1674).
    IfaceImport.setRequestedStd(pp.requestedProvided());
    IfaceImport.setTakenStd(o.takenStd());
    pp.setIfaceVersionReader(&ifaceUnreadableOf);
    pp.setDefinesReader(&definesOfLibrary);
    pp.setProvidesReader(&providesOfLibrary);
    pp.setStdStateReader(&stdStateOfLibrary);
    pp.preProvide(o.preProvided());
    pp.preCarry(o.preCarried());
    // libRuntime: building it, its files are the module's own; a program
    // imports the target's prebuilt one first of all, so what it provides is
    // never read as source after it (an explicit #import "Par.xc" included).
    if (o.runtimeMembers() != (Array*)0)
        {
        pp.setRuntimeMembers(o.runtimeMembers());
        pp.setRuntimeAllStd(o.runtimeAllStd());
        if (o.runtimeShared() != (Array*)0 && !o.runtimeAllStd())
            pp.setSharedTail(o.runtimeShared());
        }
    else if (o.runtimeLibDir() != (String*)0)
        {
        pp.addLibraryPath(o.runtimeLibDir());
        Array* offer = IfaceImport.providesOf(o.runtimeLibFile());
        // A program that loads plugins takes libRuntime as an import at its
        // Plugin.xc, on the targets that share state (#1696): it adopts
        // libRuntime's slots and binds its state to libRuntime's copy, as its
        // plugins do (below). Every other unit binds to libRuntime only where
        // it imports a file libRuntime provides, as before.
        if (!o.emitLib() && Frontend.sharesStdState(o.targetRow()))
            {
            if (offer == (Array*)0)
                offer = new Array();
            offer.add((Object*)String.withCString("Plugin.xc"));
            }
        pp.offerRuntime(offer);
        // The standard library from libRuntimeSupport (#566): FloatPack.xc
        // stays source, as ParSoftFloat.xc does everywhere, so a par block on
        // the GPU has its routines' bodies to print into the kernel.
        if (o.foundationLib())
            {
            Array* src = new Array();
            src.add((Object*)String.withCString("FloatPack.xc"));
            pp.setSourceAlso(src);
            }
        // …and a plugin (a bundle) takes it before anything else, so it binds
        // to the copy its host binds to.
        if (o.bundle() && Frontend.sharesStdState(o.targetRow()))
            pp.setTakeRuntimeFirst(true);
        // `libRuntimeSupport.dylib` is imported as <RuntimeSupport>.
        String* base = o.runtimeLibFile().lastPathComponent();
        u32 dot = base.byteIndexOf(String.withCString("."));
        if (base.hasPrefix(String.withCString("lib")) && dot != String.notFound() && dot > (u32)3)
            pp.setRuntimeName(base.substringBytes((u32)3, dot - (u32)3));
        }
    // An xc library carries the standard-library files it uses beyond those
    // it takes from libRuntime or another library, and they are its own, as
    // libRuntime's members are: exported, declared in its interface and named
    // in its `provides`. A client then compiles no copy of them. Before, it
    // compiled its own methods over the library's vtables and state, so a
    // call crossed between two copies of one class: the client's
    // CoderDeflate.deflate filled the client's tables and the library's
    // _compress, reached through the library's vtable, read its own, still
    // empty (#1695). One copy of each class per process, code and state.
    if (o.emitLib() && o.runtimeMembers() == (Array*)0)
        pp.setRuntimeAllStd(true);
    // macOS and iOS: `#import <F>` may name a system framework.
    // On exactly when the row names an Apple SDK (the reference says why).
    if (o.targetRow() != (TargetRow*)0 && o.targetRow().appleSdk() != (String*)0)
        pp.enableAppleFrameworks(appleSdkFor(o));
    // Third-party libraries, in order (the reference's resolveThirdPartyRoots
    // says why): $XCC_3P; the install's own <home>/3p; its sibling
    // <home>/../3p (/opt/xcc/<version> -> /opt/xcc/3p, so an upgrade keeps
    // them); then the OS's standard place, /opt/xcc/3p (Windows:
    // %ProgramFiles%\xcc\3p). Each root once. An install's support root is
    // <home>/lib/xc, an in-tree one <home>/support.
    Array* roots = new Array();
    String* env3p = sanitiseEnvPath(Platform.env(String.withCString("XCC_3P")));
    if (env3p != 0 && Files.exists(env3p))
        roots.add((Object*)env3p);
    String* sup = supportRoot(o);
    if (sup != 0)
        {
        String* home = sup.hasSuffix(String.withCString("/lib/xc")) ? dirOf(dirOf(sup)) : dirOf(sup);
        if (home != 0)
            {
            roots.add((Object*)home.appendingPathComponent(String.withCString("3p")));
            String* up = dirOf(home);
            if (up != 0)
                roots.add((Object*)up.appendingPathComponent(String.withCString("3p")));
            }
        }
#if OS_windows
    String* pf = sanitiseEnvPath(Platform.env(String.withCString("ProgramFiles")));
    if (pf != 0)
        roots.add((Object*)pf.appendingPathComponent(String.withCString("xcc")).appendingPathComponent(String.withCString("3p")));
#else
    roots.add((Object*)String.withCString("/opt/xcc/3p"));
#endif
    Array* seen = new Array();
    for (u32 r = (u32)0; r < roots.count(); r = r + (u32)1)
        {
        String* p = (String*)roots.get(r);
        if (!Files.exists(p))
            continue;
        bool dup = false;
        for (u32 k = (u32)0; k < seen.count(); k = k + (u32)1)
            if (((String*)seen.get(k)).equals(p))
                dup = true;
        if (dup)
            continue;
        seen.add((Object*)p);
        pp.addThirdPartyRoot(p);
        }
    // The target's implicit platform header, when it has one. win64's declares
    // the Win32 entry points a program reaches the native API through; a target
    // without one simply skips it rather than failing every compile.
    if (hasPlatformPrelude(o) && !o.noPlatformPrelude())
        pp.setPrelude(String.withCString("Platform.xc"));
    // A -D on the command line comes LAST, so it wins over the target's own.
    for (u32 i = (u32)0; i < o.defs().count(); i = i + (u32)1)
        defineArg(pp, (String*)o.defs().get(i));
    // Which libRuntime the image shares, by the state it carries: a plugin
    // built against the same one shares it, any other runs on its own copies
    // (Plugin.xc, #1696). On the targets that share state.
    if (o.runtimeLibFile() != (String*)0 && Frontend.sharesStdState(o.targetRow()))
        {
        String* st = IfaceImport.runtimeStateOf(o.runtimeLibFile());
        if (st != (String*)0 && st.byteLength() > (u32)0)
            defineArg(pp, String.withFormat("XC_RUNTIME_STATE=\"%s\"", st.cString()));
        }
    return pp;
    }

// The driver's predefines, per target. These are not conveniences — inline asm
// in the runtime library reads them, and the preprocessor cannot ask a memory
// model a question, so the driver answers it here in macros.
void predefine(Preprocessor* pp, FeOptions* o)
    {
    String* plat = platformOf(o);
    bool xt = plat.equals(String.withCString("xt6502"));

    // The printf scratch buffers come from the layout's `buffers` map. xt
    // declares none, so all three are zero there; every other target keeps the
    // DEFAULT model's — the driver loads no memory model for a native backend
    // and the default one is still the flat 6502's, which is where these
    // addresses come from. They mean nothing on arm64, but the macros are
    // expanded into inline asm the library still carries, so agreeing matters
    // more than making sense.
    if (xt)
        {
        pp.define(String.withCString("XT_STDIO_FMT_BUF"), String.withCString("$0000"));
        pp.define(String.withCString("XT_PRINTF_BUF"), String.withCString("$0000"));
        pp.define(String.withCString("XT_PRINTF_DATA_BUF"), String.withCString("$0002"));
        }
    else
        {
        pp.define(String.withCString("XT_STDIO_FMT_BUF"), String.withCString("$04C0"));
        pp.define(String.withCString("XT_PRINTF_BUF"), String.withCString("$0480"));
        pp.define(String.withCString("XT_PRINTF_DATA_BUF"), String.withCString("$0482"));
        }

    // The target table's library defines: ARCH_<cpu>, OS_<os> (with OS_darwin
    // and OS_unix where they hold), LIBC_<libc> and ENV_simulator.
    //
    // NOT a silent default. When the ARCH_ macros were a chain of their own,
    // wasm32 was missing from it and fell through to ARCH_6502 — so the
    // shipped compiler built wasm against the 6502 branches of every shared
    // library, and a stored callback ended up trapping inside
    // _xtc_weak_register (bug 083). A target with no row stops here.
    if (o.targetRow() == (TargetRow*)0)
        {
        Stdio.printf("xc-fe: error: no target row for platform '%s'\n",
                     plat.cString());
        Stdio.printf("       (a shared library dispatches on ARCH_<cpu> and OS_<os>; falling\n"
                     "        back to another target's branch compiles something\n"
                     "        that builds, runs, and is wrong)\n");
        driverExit((i32)2);
        }
    Array* ms = o.targetRow().macros();
    for (u32 i = (u32)0; i < ms.count(); i = i + (u32)1)
        pp.define((String*)ms.get(i), String.withCString("1"));
    pp.define(String.withCString("BANK_DATA"), String.withCString("0"));
    pp.define(String.withCString("BANK_CODE"), String.withCString("1"));
    pp.define(String.withCString("BANK_C"), String.withCString("2"));

    // A literal in the driver too — the heap pointer's width in the SOURCE's
    // eyes, not the target's.
    pp.define(String.withCString("XTC_POINTER_WIDTH"), String.withCString("4"));

    // Checked.xc's interior-pointer lookup is the debug build's alone: under
    // =light its checks inline into loops, which must hold no call.
    // The Atari ST has no array-block table and no stack to report, so its
    // -fbounds-check makes the short checks, as =light does (#596).
    bool st68k = o.targetRow() != (TargetRow*)0 && o.targetRow().codegen().equals(String.withCString("68k"));
    pp.define(String.withCString("XT_CHECK_FULL"), String.withCString(o.boundsCheck() && o.boundsReport() && !st68k ? "1" : "0"));

    // The xtc SOFTWARE stack exists only where the hardware one is too shallow
    // for the runtime's recursion frames. xt has a 4 KB hidden hardware stack
    // and drops XTC_SP entirely; defining it there would alias the backend's
    // own spill pointer.
    if (!xt)
        {
        pp.define(String.withCString("XTC_SP_LO"), String.withCString("$82"));
        pp.define(String.withCString("XTC_SP_HI"), String.withCString("$83"));
        }
    pp.define(String.withCString("XTC_HP_LO"), String.withCString(xt ? "$8E" : "$86"));
    pp.define(String.withCString("XTC_HP_HI"), String.withCString(xt ? "$8F" : "$87"));
    if (xt)
        pp.define(String.withCString("XTC_TARGET_BANKED"), String.withCString("1"));
    else
        pp.define(String.withCString("XTC_TARGET_STANDARD"), String.withCString("1"));
    pp.define(String.withCString("XTC_TARGET_SHADOW"), String.withCString("0"));
    pp.define(String.withCString("XTC_HAS_CLOAKED"), String.withCString("0"));
    pp.define(String.withCString("XTC_LIB_HWSTACK"), String.withCString(xt ? "1" : "0"));
    }

void defineArg(Preprocessor* pp, String* arg)
    {
    u32 eq = arg.indexOfByte((u8)'=');
    if (eq == String.notFound())
        {
        pp.define(arg, String.withCString("1"));
        return;
        }
    pp.define(arg.substringBytes((u32)0, eq), arg.substringFromByte(eq + (u32)1));
    }

// The module name is the file's basename with its extension removed.
String* moduleNameOf(String* path)
    {
    u32 slash = String.notFound();
    for (u32 i = (u32)0; i < path.byteLength(); i = i + (u32)1)
        if (path.byteAt(i) == (u8)'/')
            slash = i;
    String* base = (slash == String.notFound()) ? path : path.substringFromByte(slash + (u32)1);
    u32 dot = String.notFound();
    for (u32 i = (u32)0; i < base.byteLength(); i = i + (u32)1)
        if (base.byteAt(i) == (u8)'.')
            dot = i;
    if (dot == String.notFound())
        return base;
    return base.substringBytes((u32)0, dot);
    }


// ── --emit-python (#774) ─────────────────────────────────────────────────
// A library's exported definitions (an `extern` function with a body) as a
// Python module: ctypes over the library, no C compiler and no CPython
// headers on the user's side. Integers, floats, bool and `string` (UTF-8)
// cross as themselves, and tensors through DLPack, with no copy either way.
// A function that throws or takes or returns a tensor is called through a
// shim: it converts the tensors and turns an error into a status and a
// message, which Python raises as RuntimeError.

// A tensor<T, R> type DLPack has a form for: T a plain integer, float or
// bool. Its T and R through the out parameters.
bool pyTensor(String* t, String** elem, u32* rank)
{
    if (t == (String*)0)
        return false;
    String* e = (String*)0;
    String* r = (String*)0;
    // As written (tensor<f32, 2>), or as sema names its class (__tensor_f32_2).
    String* cls = String.withCString("__tensor_");
    if (t.hasPrefix(String.withCString("tensor<")) && t.hasSuffix(String.withCString(">")))
        {
        String* inner = t.substringBytes((u32)7, t.byteLength() - (u32)8);
        u32 comma = inner.byteLength();
        while (comma > (u32)0 && inner.byteAt(comma - (u32)1) != (u8)',')
            comma = comma - (u32)1;
        if (comma == (u32)0)
            return false;
        e = inner.substringBytes((u32)0, comma - (u32)1).trimmed();
        r = inner.substringFromByte(comma).trimmed();
        }
    else if (t.hasPrefix(cls) && t.byteLength() > cls.byteLength() + (u32)2)
        {
        u32 us = t.byteLength() - (u32)2;
        if (t.byteAt(us) != (u8)'_')
            return false;
        e = t.substringBytes(cls.byteLength(), us - cls.byteLength());
        r = t.substringFromByte(us + (u32)1);
        }
    else
        return false;
    u8* ok[13] = { "bool", "i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64", "f16", "bf16", "f32", "f64" };
    bool known = false;
    for (u32 i = (u32)0; i < (u32)13; i = i + (u32)1)
        if (e.equals(String.withCString(ok[i])))
            known = true;
    if (!known || r.byteLength() != (u32)1 || r.byteAt((u32)0) < (u8)'1' || r.byteAt((u32)0) > (u8)'8')
        return false;
    if (elem != (String**)0)
        *elem = e;
    if (rank != (u32*)0)
        *rank = (u32)(r.byteAt((u32)0) - (u8)'0');
    return true;
}

// The ctypes type for an xc parameter or result type, or null when it does
// not cross (an object, a struct by value, a callback, a raw pointer). A
// tensor crosses as its DLManagedTensor's address.
String* pyCType(String* t)
{
    if (t == (String*)0) return (String*)0;
    u8* names[12] = { "i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64", "float", "double", "bool", "string" };
    u8* ctys[12] = { "c_int8", "c_uint8", "c_int16", "c_uint16", "c_int32", "c_uint32", "c_int64", "c_uint64",
                     "c_float", "c_double", "c_bool", "c_char_p" };
    for (u32 i = (u32)0; i < (u32)12; i = i + (u32)1)
        if (t.equals(String.withCString(names[i])))
            return String.withCString(ctys[i]);
    // `string` is u8* once sema has read it: a NUL-terminated UTF-8 string.
    if (t.equals(String.withCString("u8*")))
        return String.withCString("c_char_p");
    if (pyTensor(t, (String**)0, (u32*)0))
        return String.withCString("c_void_p");
    return (String*)0;
}

// An exported definition Python can call: `extern`, a body, at file scope,
// and every type crossing; `why` says what does not.
bool pyBindable(Node* d, String** why)
{
    if (d.kind() != (u16)nkFunctionDecl || !d.hasFlag((u32)NF_EXTERN) || !IfaceWrite.hasBody(d) || d.name() == (String*)0)
        return false;
    if (d.name().hasPrefix(String.withCString("_")))
        return false;
    if (d.hasFlag((u32)NF_VARARGS))
        {
        *why = String.withCString("it takes a variable argument list");
        return false;
        }
    String* r = d.op();
    if (r != (String*)0 && !r.equals(String.withCString("void")) && pyCType(r) == (String*)0)
        {
        *why = String.withFormat("its result is a %s", r.cString());
        return false;
        }
    for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
        {
        Node* p = d.kid(i);
        if (p.kind() != (u16)nkParam) continue;
        if (pyCType(p.op()) == (String*)0)
            {
            *why = String.withFormat("its parameter '%s' is a %s", p.name() == (String*)0 ? "?" : p.name().cString(),
                                     p.op() == (String*)0 ? "?" : p.op().cString());
            return false;
            }
        }
    return true;
}

// Does the library run par blocks on CUDA, so its module takes tensors in
// CUDA memory without a copy (#774): x86-64 Windows, or x86-64 Linux on
// glibc, with GPU kernels.
bool pyCuda(FeOptions* o)
{
    TargetRow* r = o.targetRow();
    if (r == (TargetRow*)0 || o.parCpuOnly() || !r.cpu().equals(String.withCString("x86_64")))
        return false;
    return r.os().equals(String.withCString("windows"))
        || (r.os().equals(String.withCString("linux")) && r.libc().equals(String.withCString("glibc")));
}

// Does a bindable definition go through a shim: it throws, or a tensor
// crosses.
bool pyShimmed(Node* d)
{
    if (d.hasFlag((u32)NF_THROWS) || pyTensor(d.op(), (String**)0, (u32*)0))
        return true;
    for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
        {
        Node* p = d.kid(i);
        if (p.kind() == (u16)nkParam && pyTensor(p.op(), (String**)0, (u32*)0))
            return true;
        }
    return false;
}

// Does a bindable definition take or return a tensor?
bool pyShimTensors(Node* d)
{
    if (pyTensor(d.op(), (String**)0, (u32*)0))
        return true;
    for (u32 i = (u32)0; i < d.kidCount(); i = i + (u32)1)
        if (d.kid(i).kind() == (u16)nkParam && pyTensor(d.kid(i).op(), (String**)0, (u32*)0))
            return true;
    return false;
}

// Does any bindable definition take or return a tensor (the module then
// carries Tensor.xc, whose Tensor.fromDLPack and toDLPack the shims call)?
bool pyTakesTensors(Node* program)
{
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        String* why = (String*)0;
        if (!pyBindable(d, &why)) continue;
        if (pyTensor(d.op(), (String**)0, (u32*)0)) return true;
        for (u32 j = (u32)0; j < d.kidCount(); j = j + (u32)1)
            if (d.kid(j).kind() == (u16)nkParam && pyTensor(d.kid(j).op(), (String**)0, (u32*)0))
                return true;
        }
    return false;
}

// __xcpy_<name>(params…, <result>* r, u8* msg, u32 cap) -> 0, or 1 with the
// error's message in msg, for each bindable definition that throws or takes
// or returns a tensor. A tensor parameter arrives as a DLManagedTensor the
// shim takes over (Tensor.fromDLPack, then a check of T and R), a tensor
// result leaves as one (Tensor.toDLPack). Each DLManagedTensor not yet taken
// when one is refused is released, so none leaks.
void injectPythonShims(Node* program, FeOptions* o)
{
    bool cuda = pyCuda(o);
    String* src = new String();
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        String* why = (String*)0;
        if (!pyBindable(d, &why) || !pyShimmed(d)) continue;
        bool hasRet = d.op() != (String*)0 && !d.op().equals(String.withCString("void"));
        bool retTensor = hasRet && pyTensor(d.op(), (String**)0, (u32*)0);
        String* params = new String();
        String* args = new String();
        String* take = new String();
        String* drop = new String();
        u32 k = (u32)0;
        for (u32 j = (u32)0; j < d.kidCount(); j = j + (u32)1)
            {
            Node* p = d.kid(j);
            if (p.kind() != (u16)nkParam) continue;
            String* elem = (String*)0;
            u32 rank = (u32)0;
            if (k > (u32)0) args.appendCString(", ");
            if (pyTensor(p.op(), &elem, &rank))
                {
                params.appendFormat("pointer __a%u, ", k);
                String* pnm = p.name() == (String*)0 ? String.withCString("?") : p.name();
                take.appendFormat("__p%u = (pointer)0;\n", k);
                // In CUDA memory: adopted by the par runtime, no copy (#774).
                if (cuda)
                    take.appendFormat("String* __w%u = (String*)0;\nObject* __o%u = ParCuda.dlpackAdopt(__a%u, &__w%u);\n"
                                      "if (__w%u != (String*)0) Tensor.__refuse(String.withFormat(\"argument '%s': %%s\", __w%u.cString()));\n"
                                      "Tensor* __t%u = __o%u != (Object*)0 ? Tensor.fromDLPackOwned(__a%u, ParCuda.dlpackHost(__o%u), __o%u)"
                                      " : Tensor.fromDLPack(__a%u);\n",
                                      k, k, k, k, k, pnm.cString(), k, k, k, k, k, k, k);
                else
                    take.appendFormat("Tensor* __t%u = Tensor.fromDLPack(__a%u);\n", k, k);
                take.appendFormat("__t%u.__expect(\"%s\", (u64)%u, \"%s\", \"argument '%s'\");\n",
                                  k, elem.cString(), rank, elem.cString(), pnm.cString());
                drop.appendFormat("if (__p%u != (pointer)0) Tensor.dropDLPack(__p%u);\n", k, k);
                args.appendFormat("__t%u.as<%s, %u>()", k, elem.cString(), rank);
                }
            else
                {
                params.appendFormat("%s __a%u, ", p.op().cString(), k);
                args.appendFormat("__a%u", k);
                }
            k = k + (u32)1;
            }
        src.appendFormat("extern i32 __xcpy_%s(%s%s%su8* __msg, u32 __cap)\n{\n", d.name().cString(), params.cString(),
                         hasRet ? (retTensor ? "pointer" : d.op().cString()) : "", hasRet ? "* __r, " : "");
        // Each tensor argument's DLManagedTensor, until the shim takes it.
        for (u32 j = (u32)0; j < k; j = j + (u32)1)
            {
            Node* p = (Node*)0;
            u32 seen = (u32)0;
            for (u32 q = (u32)0; q < d.kidCount(); q = q + (u32)1)
                if (d.kid(q).kind() == (u16)nkParam)
                    {
                    if (seen == j) p = d.kid(q);
                    seen = seen + (u32)1;
                    }
            if (p != (Node*)0 && pyTensor(p.op(), (String**)0, (u32*)0))
                src.appendFormat("pointer __p%u = __a%u;\n", j, j);
            }
        src.appendFormat("try {\n%s", take.cString());
        if (retTensor && cuda)
            src.appendFormat("pointer __m = Tensor.toDLPack(Tensor.of(%s(%s)));\nParCuda.dlpackDevice(__m);\n*__r = __m;\n",
                             d.name().cString(), args.cString());
        else if (retTensor)
            src.appendFormat("*__r = Tensor.toDLPack(Tensor.of(%s(%s)));\n", d.name().cString(), args.cString());
        else
            src.appendFormat("%s%s(%s);\n", hasRet ? "*__r = " : "", d.name().cString(), args.cString());
        // What par has queued on a GPU is finished before Python sees the
        // tensors again (#774).
        if (cuda && pyShimTensors(d))
            src.appendCString("ParDevice.deferDrain();\n");
        src.appendFormat("}\ncatch (e) {\n%s", drop.cString());
        src.appendCString("Error* er = (Error*)(Object*)e;\nString* m = er.message();\nu32 n = (u32)0;\n"
                          "if (m != (String*)0) { u8* b = m.cString(); while (b[n] != (u8)0 && n + (u32)1 < __cap) { __msg[n] = b[n]; n = n + (u32)1; } }\n"
                          "if (__cap > (u32)0) __msg[n] = (u8)0;\nreturn (i32)1;\n}\nreturn (i32)0;\n}\n");
        }
    // What Python calls to free a returned tensor it never handed on.
    if (pyTakesTensors(program))
        src.appendCString("extern void __xcpy_dlpack_drop(pointer m) { Tensor.dropDLPack(m); }\n");
    if (src.byteLength() == (u32)0)
        return;
    Lexer* lex = Lexer.with(src, String.withCString("<python-shims>"));
    Parser* parser = Parser.with(lex.tokenise());
    parser.addTypeName(String.withCString("String"));
    parser.addTypeName(String.withCString("Error"));
    parser.addTypeName(String.withCString("Object"));
    parser.addTypeName(String.withCString("Tensor"));
    parser.addTypeName(String.withCString("TensorError"));
    parser.addTypeName(String.withCString("ParCuda"));
    parser.addTypeName(String.withCString("ParDevice"));
    Node* synth = parser.parse();
    if (synth == 0)
        return;
    for (u32 i = (u32)0; i < synth.kidCount(); i = i + (u32)1)
        program.add(synth.kid(i));
}

// The module's helpers for tensors: one taken in through DLPack (its
// capsule's DLManagedTensor, which the shim takes over: the capsule is
// renamed "used_dltensor", as the protocol says), and one given back (an
// object with __dlpack__ and __dlpack_device__, so numpy.from_dlpack or
// torch.from_dlpack take it without a copy).
void pyTensorHelpers(String* py, bool cuda)
{
    py.appendCString(
        "_capi_get = ctypes.PYFUNCTYPE(ctypes.c_void_p, ctypes.py_object, ctypes.c_char_p)((\"PyCapsule_GetPointer\", ctypes.pythonapi))\n"
        "_capi_rename = ctypes.PYFUNCTYPE(ctypes.c_int, ctypes.py_object, ctypes.c_char_p)((\"PyCapsule_SetName\", ctypes.pythonapi))\n"
        "_capi_valid = ctypes.PYFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_char_p)((\"PyCapsule_IsValid\", ctypes.pythonapi))\n"
        "_capi_ptr = ctypes.PYFUNCTYPE(ctypes.c_void_p, ctypes.c_void_p, ctypes.c_char_p)((\"PyCapsule_GetPointer\", ctypes.pythonapi))\n"
        "_capi_new = ctypes.PYFUNCTYPE(ctypes.py_object, ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p)((\"PyCapsule_New\", ctypes.pythonapi))\n"
        "_DLTENSOR = b\"dltensor\"\n_USED = b\"used_dltensor\"\n"
        "_lib.__xcpy_dlpack_drop.argtypes = [ctypes.c_void_p]\n_lib.__xcpy_dlpack_drop.restype = None\n\n"
        "@ctypes.CFUNCTYPE(None, ctypes.c_void_p)\n"
        "def _capsule_free(cap):\n"
        "    # A capsule nobody took: its tensor is released.\n"
        "    if _capi_valid(cap, _DLTENSOR):\n"
        "        _lib.__xcpy_dlpack_drop(_capi_ptr(cap, _DLTENSOR))\n\n"
        "_CAPSULE_FREE = ctypes.cast(_capsule_free, ctypes.c_void_p).value\n\n"
        "# Memory the CPU addresses: its own (kDLCPU), pinned host memory\n"
        "# (kDLCUDAHost, kDLROCMHost) and CUDA managed memory (kDLCUDAManaged).\n"
        "_CPU_MEMORY = (1, 3, 11, 13)\n");
    // Built for CUDA (#774): CUDA memory too (kDLCUDA), which the library's
    // par runtime adopts without a copy.
    py.appendCString(cuda ? "_GPU_MEMORY = (2,)\n\n" : "_GPU_MEMORY = ()\n\n");
    py.appendCString(
        "def _tensor_in(x, what):\n"
        "    if not hasattr(x, \"__dlpack__\"):\n"
        "        raise TypeError(\"%s: a tensor is wanted (an object with __dlpack__, such as a numpy array), not %s\" % (what, type(x).__name__))\n"
        "    dev = x.__dlpack_device__() if hasattr(x, \"__dlpack_device__\") else (1, 0)\n"
        "    if dev[0] in _GPU_MEMORY:\n"
        "        # The producer's work is ordered before the library's, which runs\n"
        "        # on CUDA's legacy default stream (DLPack's stream 1).\n"
        "        cap = x.__dlpack__(stream=1)\n"
        "        p = _capi_get(cap, _DLTENSOR)\n"
        "        _capi_rename(cap, _USED)\n"
        "        return p\n"
        "    if dev[0] not in _CPU_MEMORY:\n"
        "        raise ValueError(\"%s: a tensor on device type %d, whose memory the CPU cannot address\" % (what, dev[0]))\n"
        "    if dev[0] == 1:\n"
        "        cap = x.__dlpack__()\n"
        "    else:\n"
        "        # A device's memory: what the producer has queued on it is finished\n"
        "        # first (PyTorch's synchronize), and no stream is asked for.\n"
        "        if getattr(type(x), \"__module__\", \"\").startswith(\"torch\"):\n"
        "            import torch\n"
        "            if torch.cuda.is_available():\n"
        "                torch.cuda.synchronize()\n"
        "        cap = x.__dlpack__(stream=-1)\n"
        "    p = _capi_get(cap, _DLTENSOR)\n"
        "    _capi_rename(cap, _USED)\n"
        "    return p\n\n"
        "class Tensor:\n"
        "    \"\"\"A tensor the library returned: hand it to numpy.from_dlpack or torch.from_dlpack, once.\"\"\"\n"
        "    __slots__ = (\"_p\",)\n"
        "    def __init__(self, p):\n"
        "        self._p = p\n"
        "    def __dlpack__(self, stream=None, **kwargs):\n"
        "        if self._p is None:\n"
        "            raise BufferError(\"this tensor was already handed on\")\n"
        "        p, self._p = self._p, None\n"
        "        return _capi_new(p, _DLTENSOR, _CAPSULE_FREE)\n"
        "    def __dlpack_device__(self):\n"
        "        # As its DLManagedTensor says: the CPU, or a CUDA device.\n"
        "        if self._p is None:\n"
        "            return (1, 0)\n"
        "        return (ctypes.c_int32.from_address(self._p + 8).value, ctypes.c_int32.from_address(self._p + 12).value)\n"
        "    def __del__(self):\n"
        "        if self._p is not None:\n"
        "            _lib.__xcpy_dlpack_drop(self._p)\n"
        "            self._p = None\n\n");
}

// The module itself, beside the library: <name>.py for lib<name>.<ext>.
// Each definition it cannot bind is said once, on stderr, and left out.
void writePythonModule(Node* program, FeOptions* o)
{
    String* lib = o.output() == (String*)0 ? String.withCString("a.out") : o.output();
    String* base = lib.lastPathComponent();
    String* mod = String.withString(base);
    u32 dot = mod.byteIndexOf(String.withCString("."));
    if (dot != String.notFound()) mod = mod.substringBytes((u32)0, dot);
    if (mod.hasPrefix(String.withCString("lib"))) mod = mod.substringFromByte((u32)3);
    String* py = new String();
    py.appendFormat("# %s.py: the xc library %s, through ctypes (xcc --emit-python).\n", mod.cString(), base.cString());
    py.appendCString("# Generated: edit the xc source instead.\nimport ctypes, os\n\n");
    py.appendFormat("_lib = ctypes.CDLL(os.path.join(os.path.dirname(os.path.abspath(__file__)), \"%s\"))\n\n", base.cString());
    if (pyTakesTensors(program))
        pyTensorHelpers(py, pyCuda(o));
    for (u32 i = (u32)0; i < program.kidCount(); i = i + (u32)1)
        {
        Node* d = program.kid(i);
        String* why = (String*)0;
        if (!pyBindable(d, &why))
            {
            if (why != (String*)0)
                Stdio.error(String.withFormat("xcc: --emit-python: '%s' is left out of %s.py: %s\n", d.name().cString(), mod.cString(), why.cString()));
            continue;
            }
        String* nm = d.name();
        bool hasRet = d.op() != (String*)0 && !d.op().equals(String.withCString("void"));
        bool str = hasRet && pyCType(d.op()).equals(String.withCString("c_char_p"));
        bool retTensor = hasRet && pyTensor(d.op(), (String**)0, (u32*)0);
        String* argT = new String();
        String* params = new String();
        String* conv = new String();
        u32 k = (u32)0;
        for (u32 j = (u32)0; j < d.kidCount(); j = j + (u32)1)
            {
            Node* p = d.kid(j);
            if (p.kind() != (u16)nkParam) continue;
            String* ct = pyCType(p.op());
            argT.appendFormat("ctypes.%s, ", ct.cString());
            String* pn = p.name() != (String*)0 ? p.name() : String.withFormat("a%u", k);
            if (k > (u32)0) params.appendCString(", ");
            params.append(pn);
            if (pyTensor(p.op(), (String**)0, (u32*)0))
                conv.appendFormat("_tensor_in(%s, \"argument '%s'\"), ", pn.cString(), pn.cString());
            else if (ct.equals(String.withCString("c_char_p")))
                conv.appendFormat("%s.encode(\"utf-8\"), ", pn.cString());
            else
                conv.appendFormat("%s, ", pn.cString());
            k = k + (u32)1;
            }
        if (pyShimmed(d))
            {
            py.appendFormat("_lib.__xcpy_%s.argtypes = [%s%sctypes.c_char_p, ctypes.c_uint32]\n", nm.cString(), argT.cString(),
                            hasRet ? String.withFormat("ctypes.POINTER(ctypes.%s), ", pyCType(d.op()).cString()).cString() : "");
            py.appendFormat("_lib.__xcpy_%s.restype = ctypes.c_int32\n", nm.cString());
            py.appendFormat("def %s(%s):\n", nm.cString(), params.cString());
            if (hasRet)
                py.appendFormat("    r = ctypes.%s()\n", pyCType(d.op()).cString());
            py.appendCString("    m = ctypes.create_string_buffer(1024)\n");
            py.appendFormat("    if _lib.__xcpy_%s(%s%sm, 1024):\n", nm.cString(), conv.cString(), hasRet ? "ctypes.byref(r), " : "");
            py.appendCString("        raise RuntimeError(m.value.decode(\"utf-8\", \"replace\"))\n");
            if (retTensor)
                py.appendCString("    return Tensor(r.value)\n\n");
            else if (hasRet)
                py.appendCString(str ? "    return r.value.decode(\"utf-8\") if r.value is not None else None\n\n" : "    return r.value\n\n");
            else
                py.appendCString("    return None\n\n");
            continue;
            }
        py.appendFormat("_lib.%s.argtypes = [%s]\n", nm.cString(), argT.cString());
        py.appendFormat("_lib.%s.restype = %s\n", nm.cString(), hasRet ? String.withFormat("ctypes.%s", pyCType(d.op()).cString()).cString() : "None");
        py.appendFormat("def %s(%s):\n", nm.cString(), params.cString());
        if (str)
            py.appendFormat("    r = _lib.%s(%s)\n    return r.decode(\"utf-8\") if r is not None else None\n\n", nm.cString(), conv.cString());
        else
            py.appendFormat("    return _lib.%s(%s)\n\n", nm.cString(), conv.cString());
        }
    String* dir = lib.deletingLastPathComponent();
    String* path = dir.byteLength() > (u32)0 ? String.withFormat("%s/%s.py", dir.cString(), mod.cString())
                                             : String.withFormat("%s.py", mod.cString());
    if (!Files.writeText(path, py))
        Stdio.error(String.withFormat("xcc: --emit-python: cannot write %s\n", path.cString()));
}
