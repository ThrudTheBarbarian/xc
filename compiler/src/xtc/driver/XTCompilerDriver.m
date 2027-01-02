#import "XTCompilerDriver.h"
#import "XTDesignableSynthesis.h"
#import "XTPreprocessor.h"
#import "XTLexer.h"
#import "XTToken.h"
#import "XTParser.h"
#import "XTDeclNodes.h"
#import "XTTypeTable.h"
#import "XTPointerType.h"
#import "XTSemanticAnalyzer.h"
#import "XTIR.h"
#import "XTIRLowering.h"
#import "XTIRSupport.h"
#import "XTIRParCheck.h"
#import "XTIRVerifier.h"
#import "XTIRModule.h"
#import "XTIRSymbol.h"
#import "XTIRPrinter.h"
#import "XTArm64Backend.h"
#import "XT6502Backend.h"
#import "XTIRRuntimeEmitter.h"
#import "XTIROptPipeline.h"
#import "XAAssembler.h"
#import "XTDwarfReader.h"
#import "XTDwarfInterface.h"
#import "XTType.h"
#import "XTStructType.h"
#import "XTArrayType.h"
#import "XTEnumType.h"
#import "XTFunctionType.h"
#import "XTSourceLocation.h"

// The full legacy pipeline (preproc → lex → parse → sema → AST codegen → xta)
// is preserved as `XTCompilerDriver.m.old-codegen`. The current driver runs
// the new-IR pipeline (preproc → lex → parse → sema → IR-lower → verify →
// backend) and writes the raw backend asm to -o or stdout. Runtime/heap/ARC
// wrapping (the corpus-harness `buildXt6502Stub` / `buildStubCForFunction`
// glue) is NOT yet emitted from the driver — see the deferred task to factor
// that out of the corpus harness into a shared helper.

#import "XTInterfaceImporter.h"
#import "XTInterfaceSerializer.h"

// The targets whose images share the state of the standard-library files they
// carry (#1696): Mach-O (arm64 macOS, iOS), ELF (x86-64 and arm64 Linux,
// Android) and win64. As the port's Frontend.sharesStdState.
static BOOL XTSharesStdState(XTTarget* t)
    {
    if (!t)
        return NO;
    if ([t.cpu isEqualToString:@"arm64"])
        return [t.os isEqualToString:@"macos"] || [t.os isEqualToString:@"ios"] || [t.os isEqualToString:@"linux"]
               || [t.os isEqualToString:@"android"];
    return [t.cpu isEqualToString:@"x86_64"] && ([t.os isEqualToString:@"linux"] || [t.os isEqualToString:@"windows"]);
    }

// The targets whose LIBRARIES share that state with each other (#1696): those
// above, and wasm32, whose libraries share the program's memory. As the port's
// Frontend.sharesLibStdState.
static BOOL XTSharesLibStdState(XTTarget* t)
    {
    return XTSharesStdState(t) || (t && [t.cpu isEqualToString:@"wasm32"]);
    }

// The statements returning a new instance of class k, k in [lo, hi): a
// binary search of k over the names (#2148's table, pointer-free). As the
// port's classTableMake.
static void XTClassTableMake(NSMutableString* src, NSArray<NSString*>* names, NSUInteger lo, NSUInteger hi)
    {
    if (hi - lo == 1)
        {
        [src appendFormat:@"return (Object*)new %@();\n", names[lo]];
        return;
        }
    NSUInteger mid = (lo + hi) / 2;
    [src appendFormat:@"if (k < (i32)%lu)\n{\n", (unsigned long)mid];
    XTClassTableMake(src, names, lo, mid);
    [src appendString:@"}\n"];
    XTClassTableMake(src, names, mid, hi);
    }

@implementation XTCompilerDriver
    {
    NSUInteger _goalDirective;   // the unit's #goal, read after preprocessing
    BOOL _pluginUnit;            // a plugin host or a library on a target that shares state (#1853, #1908)
    NSMutableDictionary* _stdBindRecs; // the classes bound to a library's copies, by name to its record (#1762)
    NSString* _stdBindPkg;              // wasm32: that library's package, or nil
    NSSet<NSString*>* _libraryFiles;   // the library's files, which --par-style=auto leaves alone
    NSSet<NSString*>* _ownLibs;        // the imported libraries a file of the program imports (#786), or nil
    NSSet<NSString*>* _seenLibs;       // every library the preprocessor saw imported (#786), or nil
    BOOL _parAutoImport;               // --par-style=auto wraps a loop in a program without Par.xc: import it
    BOOL _parAutoDemoted;              // …and par-check then demoted every block it made: parsed once more without the runtime (#1709)
    BOOL _tensorImport;                // the unit uses a tensor type: TensorStorage.xc is imported
    BOOL _secretImport;                // the unit declares a secret: Memory.xc is imported (#1605)
    BOOL _tookPendingRuntime;          // win64: an imported xc library made it take libRuntime (#1642)
    BOOL _classArenaImport;            // m68k: the unit takes `&arr[i]`, so ClassArena.xc is imported (#636)
    BOOL _parMatmul;                   // a grid block may be a matrix product: PAR_MATMUL is 1
    NSMutableArray<NSString*>* _preProvided;  // std files a library provides, skipped from the start (#1695)
    NSMutableDictionary<NSString*, NSMutableArray<NSString*>*>* _takenStd;  // …of which, taken from a library's copy, library file name -> files (#1762)
    BOOL _stdTakeRestart;                     // shareStdlibStateIn took some: the pass again
    NSMutableArray<NSString*>* _preCarried;   // …and those one carries as source, never this library's own
    NSArray<NSString*>* _tensorKernels;  // the kernels of its tensor expressions (signatures), sema's ask
    NSArray<NSString*>* _tensorRegions;  // its tensor statements to write as regions (#2116), sema's ask
    NSArray<NSString*>* _stdlibDirs;   // the preprocessor's standard-library directories
    NSString* _cryptoLibDir;           // the Crypto framework's files the standard library compiles in (#1794)
    NSMutableSet<NSString*>* _noDebugInfoWarned;   // libraries already warned about, once across a --par-style=auto restart
    NSSet<NSString*>* _libGlobals;     // the imported libraries' public globals (#1635): dllimport on win64
    NSMutableSet<NSString*>* _objImportNames; // an object's (-c) globals and checks: linked, so never dllimport (#1784)
    BOOL _classNamesUsed;              // sema found a call to Object.className()/newInstanceOfClass(): the class-name table is on
    BOOL _atFmtUsed;                   // sema found a printf-family format holding `%@`: HAS_ATFMT is 1
    NSUInteger _packRoutines;          // sema found a small float: its routine files (1 FloatPack, 2 FloatPackKinds)
    BOOL _arm9LibcWarned;              // the arm9 missing-libc warning, once across a restart
    }

#pragma mark - Standard-library state across a library boundary

// The name of a standard-library file within its directory, or nil.
static NSString* stdlibNameOf(NSString* absPath, NSArray<NSString*>* dirs)
    {
    for (NSString* dir in dirs)
        {
        NSString* pre = [dir stringByAppendingString:@"/"];
        if ([absPath hasPrefix:pre])
            return [absPath substringFromIndex:pre.length];
        }
    return nil;
    }

// Where `#import <name>` finds a standard-library file: the first directory
// that has it. nil when none does.
static NSString* stdlibPathOf(NSString* name, NSArray<NSString*>* dirs)
    {
    for (NSString* dir in dirs)
        {
        NSString* p = [[dir stringByAppendingPathComponent:name] stringByStandardizingPath];
        if ([[NSFileManager defaultManager] fileExistsAtPath:p])
            return p;
        }
    return nil;
    }

// FNV-1a, 64 bits, over each name (sorted, each once) and its file's bytes,
// each followed by a NUL; 16 hex digits. The port's Frontend.xc computes the
// same (where a client's prelude list holds the stdImports it imported).
static NSString* stdStateHashOf(NSArray<NSString*>* names, NSArray<NSString*>* dirs)
    {
    uint64_t h = 0xCBF29CE484222325ULL;
    for (NSString* n in [[NSSet setWithArray:names].allObjects sortedArrayUsingSelector:@selector(compare:)])
        {
        NSData* nb = [n dataUsingEncoding:NSUTF8StringEncoding];
        NSString* p = stdlibPathOf(n, dirs);
        NSData* fb = p ? [NSData dataWithContentsOfFile:p] : nil;
        for (int part = 0; part < 2; part++)
            {
            NSData* d = part == 0 ? nb : fb;
            const uint8_t* b = d.bytes;
            for (NSUInteger i = 0; i < d.length; i++)
                {
                h ^= b[i];
                h *= 0x100000001B3ULL;
                }
            h *= 0x100000001B3ULL;   // the NUL after each part: h ^= 0 is h
            }
        }
    return [NSString stringWithFormat:@"%016llx", (unsigned long long)h];
    }

// Each named standard-library file's hash alone, which a library's interface
// records as `stdHashes`. As the port's stdFileHashes.
static NSDictionary<NSString*, NSString*>* stdFileHashes(NSArray<NSString*>* names, NSArray<NSString*>* dirs)
    {
    NSMutableDictionary<NSString*, NSString*>* out = [NSMutableDictionary dictionary];
    for (NSString* n in names)
        out[n] = stdStateHashOf(@[ n ], dirs);
    return out;
    }

// The refusal of a library built from other standard-library sources than
// this compiler's (names: the files whose state the program would share),
// naming the files that differ when its interface records their hashes. As
// the port's stdSourcesRefusal.
static NSString* stdSourcesRefusal(NSString* lib, NSDictionary* root, NSArray<NSString*>* names, NSArray<NSString*>* dirs)
    {
    NSDictionary* theirs = [root[@"stdHashes"] isKindOfClass:[NSDictionary class]] ? root[@"stdHashes"] : nil;
    NSMutableArray<NSString*>* differ = [NSMutableArray array];
    for (NSString* n in theirs ? [NSOrderedSet orderedSetWithArray:names].array : @[])
        {
        NSString* h = theirs[n];
        if (![h isKindOfClass:[NSString class]] || ![h isEqualToString:stdStateHashOf(@[ n ], dirs)])
            [differ addObject:n];
        }
    [differ sortUsingSelector:@selector(compare:)];
    NSMutableString* m = [NSMutableString stringWithFormat:@"xcc: error: %@", lib.lastPathComponent];
    if (!differ.count)
        [m appendString:@" was built from other standard-library sources than this xcc's"];
    else
        {
        [m appendString:@" was built from a different "];
        for (NSUInteger i = 0; i < differ.count; i++)
            {
            if (i > 0)
                [m appendString:i + 1 == differ.count ? @" and " : @", "];
            [m appendString:differ[i]];
            }
        [m appendString:@" than this xcc's"];
        }
    [m appendString:@", so a program cannot share its standard-library state: rebuild it with this xcc\n"];
    return m;
    }

// A standard-library file's record as a library's `bindable` holds it
// ({classes, protocols}), less what is not its ABI: the flags that say how a
// module uses a class (`instantiated`, `dealloc`), as a client's use differs
// from the library's, the parameters' names, and the full spellings of typed
// collections (#1668), erased at run time and pruned differently in a library's
// interface and a client's own record. A copy, parsed back from
// canonical JSON, so two records compare as their text does (#1762). As the
// port's stdRecordAbi.
static NSDictionary* stdRecordAbi(id rec)
    {
    if (![rec isKindOfClass:[NSDictionary class]])
        return nil;
    NSMutableDictionary* r = [NSJSONSerialization JSONObjectWithData:[[XTInterfaceSerializer canonicalJSON:rec] dataUsingEncoding:NSUTF8StringEncoding]
                                                             options:NSJSONReadingMutableContainers
                                                               error:NULL];
    for (NSString* list in @[ @"classes", @"protocols" ])
        {
        NSArray* cs = [r[list] isKindOfClass:[NSArray class]] ? r[list] : @[];
        for (NSMutableDictionary* c in cs)
            {
            if (![c isKindOfClass:[NSMutableDictionary class]])
                continue;
            [c removeObjectsForKeys:@[ @"instantiated", @"dealloc" ]];
            NSArray* ivs = [c[@"ivars"] isKindOfClass:[NSArray class]] ? c[@"ivars"] : @[];
            for (NSMutableDictionary* v in ivs)
                if ([v isKindOfClass:[NSMutableDictionary class]])
                    [v removeObjectForKey:@"generic"];
            NSArray* ms = [c[@"methods"] isKindOfClass:[NSArray class]] ? c[@"methods"] : @[];
            for (NSMutableDictionary* m in ms)
                {
                if ([m isKindOfClass:[NSMutableDictionary class]])
                    [m removeObjectForKey:@"genericReturns"];
                NSArray* ps = [m isKindOfClass:[NSDictionary class]] && [m[@"params"] isKindOfClass:[NSArray class]] ? m[@"params"] : @[];
                for (NSMutableDictionary* p in ps)
                    if ([p isKindOfClass:[NSMutableDictionary class]])
                        [p removeObjectsForKeys:@[ @"name", @"generic" ]];
                }
            }
        }
    return r;
    }

// The classes and protocols a standard-library file (by name) declares in
// this program, as a library's `bindable` holds them, less the usage flags.
// As the port's stdFileRecord.
static NSDictionary* stdFileRecord(XTProgramNode* ast, NSString* name)
    {
    NSMutableArray* cs = [NSMutableArray array];
    NSMutableArray* ps = [NSMutableArray array];
    for (XTASTNode* d in ast.declarations)
        {
        BOOL proto = [d isKindOfClass:[XTProtocolDeclNode class]];
        if (![d isKindOfClass:[XTClassDeclNode class]] && !proto)
            continue;
        NSString* dn = proto ? ((XTProtocolDeclNode*)d).protocolName : ((XTClassDeclNode*)d).className;
        if (!dn.length || [dn containsString:@"$"] || ![d.location.filename.lastPathComponent isEqualToString:name])
            continue;
        if (proto)
            [ps addObject:[XTInterfaceSerializer dictForProtocol:(XTProtocolDeclNode*)d]];
        else
            [cs addObject:[XTInterfaceSerializer dictForClass:(XTClassDeclNode*)d]];
        }
    return stdRecordAbi(@{ @"classes": cs, @"protocols": ps });
    }

static NSString* stdJson(id v)
    {
    return v ? [XTInterfaceSerializer canonicalJSON:v] : @"";
    }

static NSDictionary* stdRecordNamed(NSArray* list, NSString* name)
    {
    for (NSDictionary* r in list)
        if ([r isKindOfClass:[NSDictionary class]] && [r[@"name"] isEqual:name])
            return r;
    return nil;
    }

// The first way two lists of method records differ, for `what`; nil if they
// agree. As the port's stdMethodsDiff.
static NSString* stdMethodsDiff(NSArray* mm, NSArray* tm, NSString* what, NSString* lib, NSString* mineName)
    {
    NSUInteger mc = [mm isKindOfClass:[NSArray class]] ? mm.count : 0;
    NSUInteger tc = [tm isKindOfClass:[NSArray class]] ? tm.count : 0;
    for (NSUInteger k = 0; k < mc || k < tc; k++)
        {
        if (k >= mc)
            return [NSString stringWithFormat:@"%@'s %@.%@ is not in %@'s", lib, what, tm[k][@"name"], mineName];
        NSString* mn = mm[k][@"name"];
        if (k >= tc)
            return [NSString stringWithFormat:@"%@.%@ is not in %@'s", what, mn, lib];
        if ([stdJson(mm[k]) isEqualToString:stdJson(tm[k])])
            continue;
        if ([mn isEqual:tm[k][@"name"]])
            return [NSString stringWithFormat:@"%@.%@'s signature differs from %@'s", what, mn, lib];
        return [NSString stringWithFormat:@"%@'s methods differ from %@'s at %@.%@", what, lib, what, mn];
        }
    return nil;
    }

// The first way one copy's declarations of a file (this program's, or the
// library `mineName` names) differ from a library's. As the port's
// stdRecordDiff.
static NSString* stdRecordDiff(NSDictionary* mine, NSDictionary* theirs, NSString* lib, NSString* mineName)
    {
    for (NSString* list in @[ @"classes", @"protocols" ])
        {
        BOOL proto = [list isEqualToString:@"protocols"];
        NSArray* ml = [mine[list] isKindOfClass:[NSArray class]] ? mine[list] : @[];
        NSArray* tl = [theirs[list] isKindOfClass:[NSArray class]] ? theirs[list] : @[];
        for (NSDictionary* c in ml)
            {
            NSString* cn = c[@"name"];
            NSString* what = proto ? [@"protocol " stringByAppendingString:cn] : cn;
            NSDictionary* t = stdRecordNamed(tl, cn);
            if (!t)
                return [NSString stringWithFormat:@"%@ is not in %@'s", what, lib];
            if (![stdJson(c[@"ivars"]) isEqualToString:stdJson(t[@"ivars"])])
                return [NSString stringWithFormat:@"%@'s fields differ from %@'s", what, lib];
            if (![stdJson(c[@"parent"]) isEqualToString:stdJson(t[@"parent"])]
                || ![stdJson(c[@"protocols"]) isEqualToString:stdJson(t[@"protocols"])])
                return [NSString stringWithFormat:@"%@'s parent or protocols differ from %@'s", what, lib];
            NSString* md = stdMethodsDiff(c[@"methods"], t[@"methods"], what, lib, mineName);
            if (md)
                return md;
            if (![stdJson(c) isEqualToString:stdJson(t)])
                return [NSString stringWithFormat:@"%@ differs from %@'s", what, lib];
            }
        for (NSDictionary* t in tl)
            if (!stdRecordNamed(ml, t[@"name"]))
                return [NSString stringWithFormat:@"%@'s %@%@ is not in %@'s", lib, proto ? @"protocol " : @"", t[@"name"], mineName];
        }
    return [NSString stringWithFormat:@"its declarations differ from %@'s", lib];
    }

// A library built from other sources of some of the standard-library files a
// program shares with it: each such file is bound to the library's copy when
// this program's classes and protocols of it agree with the library's in all
// but method bodies, and the library's classes of it go in `bindOut` (class
// name -> its record). Otherwise the refusal; nil when every file binds
// (#1762). As the port's stdBindOrRefuse.
// …a file whose declarations differ goes in `takeOut` instead, when the
// library records all it declares (`bindableDecls`): the unit then takes it
// from the library, as a provided file. Refused still when the program must
// compile the file from source (keepAsSource); and the files the unit already
// takes (`taken`) are skipped. As the port.
static NSString* stdBindOrRefuse(NSString* lib, NSDictionary* root, NSArray<NSString*>* names, NSArray<NSString*>* dirs,
                                 XTProgramNode* ast, NSMutableDictionary* bindOut, NSMutableArray<NSString*>* takeOut,
                                 NSArray<NSString*>* taken)
    {
    NSDictionary* hashes = [root[@"stdHashes"] isKindOfClass:[NSDictionary class]] ? root[@"stdHashes"] : nil;
    NSDictionary* bind = [root[@"bindable"] isKindOfClass:[NSDictionary class]] ? root[@"bindable"] : nil;
    if (!hashes || !bind)
        return stdSourcesRefusal(lib, root, names, dirs);
    NSDictionary* decls = [root[@"bindableDecls"] isKindOfClass:[NSDictionary class]] ? root[@"bindableDecls"] : nil;
    NSString* ln = lib.lastPathComponent;
    NSMutableDictionary* binds = [NSMutableDictionary dictionary];
    for (NSString* n in [NSOrderedSet orderedSetWithArray:names].array)
        {
        if ([taken containsObject:n])
            continue;
        NSString* h = hashes[n];
        if ([h isKindOfClass:[NSString class]] && [h isEqualToString:stdStateHashOf(@[ n ], dirs)])
            continue;
        NSDictionary* theirs = [bind[n] isKindOfClass:[NSDictionary class]] ? bind[n] : nil;
        NSString* why = nil;
        if (!h || !theirs)
            why = [NSString stringWithFormat:@"%@ cannot share its %@", ln, n];
        else
            {
            NSDictionary* mine = stdFileRecord(ast, n);
            NSDictionary* abi = stdRecordAbi(theirs);
            if (![stdJson(mine) isEqualToString:stdJson(abi)])
                {
                why = stdRecordDiff(mine, abi, ln, @"this program");
                if (![XTPreprocessor keepAsSource:n] && decls[n])
                    {
                    [takeOut addObject:n];
                    continue;
                    }
                }
            }
        if (why)
            return [NSString stringWithFormat:@"xcc: error: %@ was built from a different %@ than this xcc's, and %@, "
                                              @"so a program cannot use it: rebuild it with this xcc\n",
                                              ln, n, why];
        NSArray* cs = [theirs[@"classes"] isKindOfClass:[NSArray class]] ? theirs[@"classes"] : @[];
        for (NSDictionary* c in cs)
            if ([c isKindOfClass:[NSDictionary class]] && [c[@"name"] isKindOfClass:[NSString class]])
                binds[c[@"name"]] = c;
        }
    [bindOut addEntriesFromDictionary:binds];
    return nil;
    }

// Two libraries built independently that both carry a standard-library file
// (`win`, the one the program binds to, and `other`, as interface roots): the
// first file they record with different sources whose declarations differ in
// more than bodies, as the refusal; nil when there is none, or when either
// records no `bindable` (an older xcc built it), as before (#1696). As the
// port's stdLibsRefusal.
static NSString* stdLibsRefusal(NSDictionary* win, NSString* winPath, NSDictionary* other, NSString* otherPath)
    {
    NSDictionary* wh = [win[@"stdHashes"] isKindOfClass:[NSDictionary class]] ? win[@"stdHashes"] : nil;
    NSDictionary* oh = [other[@"stdHashes"] isKindOfClass:[NSDictionary class]] ? other[@"stdHashes"] : nil;
    NSDictionary* wb = [win[@"bindable"] isKindOfClass:[NSDictionary class]] ? win[@"bindable"] : nil;
    NSDictionary* ob = [other[@"bindable"] isKindOfClass:[NSDictionary class]] ? other[@"bindable"] : nil;
    if (!wh || !oh || !wb || !ob)
        return nil;
    NSString* wn = winPath.lastPathComponent;
    NSString* on = otherPath.lastPathComponent;
    for (NSString* n in [ob.allKeys sortedArrayUsingSelector:@selector(compare:)])
        {
        NSDictionary* wr = [wb[n] isKindOfClass:[NSDictionary class]] ? wb[n] : nil;
        if (!wr)
            continue;
        if ([wh[n] isKindOfClass:[NSString class]] && [oh[n] isKindOfClass:[NSString class]] && [wh[n] isEqualToString:oh[n]])
            continue;
        NSDictionary* mine = stdRecordAbi(ob[n]);
        NSDictionary* abi = stdRecordAbi(wr);
        if ([stdJson(mine) isEqualToString:stdJson(abi)])
            continue;
        NSString* why = stdRecordDiff(mine, abi, wn, on);
        return [NSString stringWithFormat:@"xcc: error: %@ and %@ were built from different %@, and %@, so a program "
                                          @"cannot link both: rebuild them with the same xcc\n",
                                          on, wn, n, why];
        }
    return nil;
    }

// The classes of the standard-library files bound to a library's copy
// (#1762) become imported classes, as an interface's are: no body of theirs
// is compiled here, a call goes to the library's, and they carry the
// library's `instantiated` and `dealloc`. As the port's bindStdClasses.
static void bindStdClasses(XTProgramNode* ast, NSDictionary* recs, NSString* pkg)
    {
    for (XTASTNode* d in ast.declarations)
        {
        if (![d isKindOfClass:[XTClassDeclNode class]])
            continue;
        XTClassDeclNode* c = (XTClassDeclNode*)d;
        NSDictionary* rec = c.className ? recs[c.className] : nil;
        if (!rec)
            continue;
        c.isExternal = YES;
        if (pkg)
            c.importPackage = pkg;
        if ([rec[@"instantiated"] boolValue])
            c.usedByNew = YES;
        if ([rec[@"dealloc"] boolValue])
            c.hasDealloc = YES;
        for (XTMethodDeclNode* m in c.methods)
            [m dropBody];
        }
    }

// The names of the state a set of files declares: each top-level global, and
// each class's static data block and its once-flag.
static NSSet<NSString*>* stdStateNamesIn(XTProgramNode* ast, NSSet<NSString*>* files)
    {
    NSMutableSet<NSString*>* out = [NSMutableSet set];
    NSString* cwd = [[NSFileManager defaultManager] currentDirectoryPath];
    for (XTASTNode* d in ast.declarations)
        {
        NSString* df = d.location.filename;
        if (!df.length)
            continue;
        NSString* abs = [(df.isAbsolutePath ? df : [cwd stringByAppendingPathComponent:df]) stringByStandardizingPath];
        if (![files containsObject:abs])
            continue;
        if ([d isKindOfClass:[XTVariableDeclNode class]])
            [out addObject:((XTVariableDeclNode*)d).varName];
        else if ([d isKindOfClass:[XTClassDeclNode class]])
            {
            NSString* cn = ((XTClassDeclNode*)d).className;
            [out addObject:[@"__sdata_" stringByAppendingString:cn]];
            [out addObject:[@"__sinit_" stringByAppendingString:cn]];
            // …and each static ivar's global (`__sivar_<Class>_<ivar>`), the
            // class's state as much as its static data (#1695). Not an
            // instantiation's. As the port.
            if ([cn rangeOfString:@"$"].location == NSNotFound)
                for (XTVariableDeclNode* iv in ((XTClassDeclNode*)d).ivars)
                    if (iv.isStatic)
                        [out addObject:[NSString stringWithFormat:@"__sivar_%@_%@", cn, iv.varName]];
            // …and its vtable (2026-11-03): an object one side made is the
            // other's class too, or a checked downcast of a String the library
            // returned missed. Not an instantiation (`Blk$u32$u32`): each image
            // makes the ones it uses. As the port.
            if ([cn rangeOfString:@"$"].location == NSNotFound)
                [out addObject:[cn stringByAppendingString:@"$vtbl"]];
            }
        }
    return out;
    }

// A library EXPORTS the state of the standard-library files it was built with;
// a program or library importing one built from the same sources BINDS to it:
// those symbols become externs, and the first such library's copy is the
// process's one. Without this each image had its own RunLoop.main(), so posts
// from a program never reached a library's loop. Two libraries carrying the
// same file still keep a copy each (the client binds to the first).
// The imports, each library whose standard-library state is another's
// (`"stdState": "@<file>"`) preceded by that owner, found beside it, when the
// program does not import it already: the state is then bound to the owner,
// which is linked like any import. A client of the second library of a chain
// kept its own copy of RunLoop.main() and the like before. As the port's
// importsWithStateOwners.
// The owner a `"stdState": "@<owner>[:<hash>]"` names (#1649: the hash is of
// the library's own standard-library files). As the port's stdStateOwnerOf.
static NSString* stdStateOwnerOf(NSString* st)
    {
    NSString* o = [st substringFromIndex:1];
    NSRange c = [o rangeOfString:@":" options:NSBackwardsSearch];
    return c.location == NSNotFound ? o : [o substringToIndex:c.location];
    }

// The standard-library files a library was built with beyond those its owner's
// state covers (#1649), in the library's order. As the port's stdOwnNames.
static NSArray<NSString*>* stdOwnNames(NSArray<NSString*>* imports, NSSet<NSString*>* ownerNames)
    {
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    for (NSString* n in imports)
        if (![ownerNames containsObject:n])
            [out addObject:n];
    return out;
    }

- (NSArray<NSString*>*)importsWithStateOwners:(NSArray<NSString*>*)imports
    {
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    for (NSString* p in imports)
        {
        if (![p hasPrefix:@"framework:"])
            {
            NSString* json = [XTInterfaceImporter interfaceJSONFromLibrary:p];
            NSDictionary* root = json.length ? [XTInterfaceImporter rootFromJSON:json] : nil;
            NSString* st = [root isKindOfClass:[NSDictionary class]] ? root[@"stdState"] : nil;
            if ([st isKindOfClass:[NSString class]] && [st hasPrefix:@"@"] && st.length > 1)
                {
                NSString* owner = [p.stringByDeletingLastPathComponent stringByAppendingPathComponent:stdStateOwnerOf(st)];
                if (![imports containsObject:owner] && ![out containsObject:owner] &&
                    [[NSFileManager defaultManager] fileExistsAtPath:owner])
                    [out addObject:owner];
                }
            }
        if (![out containsObject:p])
            [out addObject:p];
        }
    return out;
    }

// The standard-library files `take` of the library `lib`, whose declarations
// differ from the library's copy (#1762): each is skipped from the start of
// the next pass and its declarations taken from the library's
// `bindableDecls`, as a provided file's are. NO, with the restart asked for.
// As the port's takeStdAndRestart.
- (BOOL)takeStd:(NSArray<NSString*>*)take from:(NSString*)lib
    {
    if (!_takenStd)
        _takenStd = [NSMutableDictionary dictionary];
    if (!_takenStd[lib.lastPathComponent])
        _takenStd[lib.lastPathComponent] = [NSMutableArray array];
    if (!_preProvided)
        _preProvided = [NSMutableArray array];
    [_takenStd[lib.lastPathComponent] addObjectsFromArray:take];
    [_preProvided addObjectsFromArray:take];
    _stdTakeRestart = YES;
    return NO;
    }

- (BOOL)shareStdlibStateIn:(nullable XTIRModule*)mod
                   program:(XTProgramNode*)ast
                  libPaths:(NSArray<NSString*>*)libPaths
                  libJsons:(NSArray<NSString*>*)libJsons
              libraryBuild:(BOOL)libraryBuild
    {
    NSArray<NSString*>* dirs = _stdlibDirs ?: @[];
    NSMutableArray<NSString*>* preludeNames = [NSMutableArray array];
    for (NSString* p in _preludeFiles)
        {
        NSString* n = stdlibNameOf(p, dirs);
        if (n)
            [preludeNames addObject:n];
        }
    // The client side: the first imported library whose stdState matches.
    NSMutableSet<NSString*>* bound = [NSMutableSet set];
    NSString* boundLib = nil;   // the library it bound to, by file name
    NSDictionary* boundRoot = nil;   // …its interface
    NSString* boundPath = nil;       // …and its path
    NSMutableSet<NSString*>* boundNames = [NSMutableSet set];   // …and the files it bound, by name
    NSString* boundPkg = nil;   // wasm32: the library's package (`libX.wasm` -> X)
    for (NSUInteger i = 0; i < libJsons.count; i++)
        {
        NSDictionary* root = [XTInterfaceImporter rootFromJSON:libJsons[i]];
        NSString* theirs = [root isKindOfClass:[NSDictionary class]] ? root[@"stdState"] : nil;
        if (![theirs isKindOfClass:[NSString class]])
            continue;
        // `@<file>`: that library's state is another's (importsWithStateOwners
        // put the owner ahead of it, so it binds there).
        if ([theirs hasPrefix:@"@"])
            continue;
        NSArray* imps = [root[@"stdImports"] isKindOfClass:[NSArray class]] ? root[@"stdImports"] : @[];
        NSMutableArray<NSString*>* names = [preludeNames mutableCopy];
        [names addObjectsFromArray:imps];
        // Built from other sources than this compiler's, the program would
        // keep a copy of the state of its own, and two
        // NotificationCenter.shared() and RunLoop.main(): refused. As the port.
        // …or, built from other sources, bound to the library's copies of
        // the files that differ where their classes agree (#1762). Decided
        // once, before lowering (mod is nil then). As the port.
        if (![stdStateHashOf(names, dirs) isEqualToString:theirs] && !mod)
            {
            NSMutableArray<NSString*>* take = [NSMutableArray array];
            NSString* why = stdBindOrRefuse(libPaths[i], root, names, dirs, ast, _stdBindRecs, take,
                                            _takenStd[libPaths[i].lastPathComponent]);
            if (why)
                {
                fputs(why.UTF8String, stderr);
                return NO;
                }
            // Files whose declarations differ from the library's copy: the
            // pass again, each taken from the library as a provided file is.
            if (take.count)
                return [self takeStd:take from:libPaths[i]];
            if (_options.useWasm32Backend && [libPaths[i].lastPathComponent hasPrefix:@"lib"])
                _stdBindPkg = [libPaths[i].lastPathComponent substringFromIndex:3].stringByDeletingPathExtension;
            }
        for (NSString* p in _preludeFiles)
            [bound addObject:p];
        [boundNames addObjectsFromArray:names];
        boundLib = libPaths[i].lastPathComponent;
        boundRoot = root;
        boundPath = libPaths[i];
        for (NSString* n in imps)
            {
            NSString* p = stdlibPathOf(n, dirs);
            if (p)
                [bound addObject:p];
            }
        if (_options.useWasm32Backend)
            {
            NSString* stem = libPaths[i].lastPathComponent;
            if ([stem hasPrefix:@"lib"])
                stem = [stem substringFromIndex:3];
            boundPkg = stem.stringByDeletingPathExtension;
            }
        break;
        }
    // A plugin host bound to libRuntime binds, too, each of the files
    // libRuntime carries for plugin hosts and their plugins that it compiles
    // (#1853), where the file hashes as libRuntime's copy does; one that
    // differs stays its own. As the port.
    BOOL pluginUnit = _pluginUnit;
    NSArray* pshared = [boundRoot[@"pluginShared"] isKindOfClass:[NSArray class]] ? boundRoot[@"pluginShared"] : @[];
    NSDictionary* phashes = [boundRoot[@"stdHashes"] isKindOfClass:[NSDictionary class]] ? boundRoot[@"stdHashes"] : @{};
    for (NSString* n in (pluginUnit ? pshared : @[]))
        {
        // Compiled here: imported, or one of the files a library being built
        // provides (libUXKit's RunLoop.xc). As the port's allSpellingsOf.
        if (![_stdlibFiles.allValues containsObject:n] && ![_runtimeFileNames.allValues containsObject:n])
            continue;
        NSString* theirsH = [phashes[n] isKindOfClass:[NSString class]] ? phashes[n] : nil;
        if (!theirsH || ![stdStateHashOf(@[n], dirs) isEqualToString:theirsH])
            continue;
        NSString* p = stdlibPathOf(n, dirs);
        if (p)
            [bound addObject:p];
        [boundNames addObject:n];
        }
    // A library whose base state is the bound library's (`@<owner>:<hash>`)
    // has state of its own besides: the standard-library files it was built
    // with beyond its owner's, which it exports. Bound to it as well, when the
    // client's copies of them hash the same (#1649). As the port.
    NSMutableDictionary<NSString*, NSString*>* boundPkgOf = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; boundLib && i < libJsons.count; i++)
        {
        NSDictionary* root = [XTInterfaceImporter rootFromJSON:libJsons[i]];
        NSString* theirs = [root isKindOfClass:[NSDictionary class]] ? root[@"stdState"] : nil;
        if (![theirs isKindOfClass:[NSString class]] || ![theirs hasPrefix:@"@"])
            continue;
        NSRange c = [theirs rangeOfString:@":" options:NSBackwardsSearch];
        if (c.location == NSNotFound || ![[theirs substringWithRange:NSMakeRange(1, c.location - 1)] isEqualToString:boundLib])
            continue;
        NSArray* imps = [root[@"stdImports"] isKindOfClass:[NSArray class]] ? root[@"stdImports"] : @[];
        NSArray<NSString*>* own = stdOwnNames(imps, boundNames);
        if (!own.count)
            continue;
        if (![stdStateHashOf(own, dirs) isEqualToString:[theirs substringFromIndex:c.location + 1]] && !mod)
            {
            NSMutableArray<NSString*>* take = [NSMutableArray array];
            NSString* why = stdBindOrRefuse(libPaths[i], root, own, dirs, ast, _stdBindRecs, take,
                                            _takenStd[libPaths[i].lastPathComponent]);
            if (why)
                {
                fputs(why.UTF8String, stderr);
                return NO;
                }
            if (take.count)
                return [self takeStd:take from:libPaths[i]];
            if (_options.useWasm32Backend && [libPaths[i].lastPathComponent hasPrefix:@"lib"])
                _stdBindPkg = [libPaths[i].lastPathComponent substringFromIndex:3].stringByDeletingPathExtension;
            }
        NSMutableSet<NSString*>* ownFiles = [NSMutableSet set];
        for (NSString* n in own)
            {
            NSString* p = stdlibPathOf(n, dirs);
            if (p)
                {
                [bound addObject:p];
                [ownFiles addObject:p];
                }
            }
        if (_options.useWasm32Backend)
            {
            NSString* stem = libPaths[i].lastPathComponent;
            if ([stem hasPrefix:@"lib"])
                {
                NSString* pkg = [stem substringFromIndex:3].stringByDeletingPathExtension;
                for (NSString* sn in stdStateNamesIn(ast, ownFiles))
                    boundPkgOf[sn] = pkg;
                }
            }
        }
    // Another library built independently, with standard-library state of
    // its own, keeps its own copy of the files it carries: a file both carry
    // is two copies in the process (#1696). Where they disagree in more than
    // bodies, refused, naming the difference. As the port.
    for (NSUInteger i = 0; !mod && boundPath && i < libJsons.count; i++)
        {
        NSDictionary* root = [XTInterfaceImporter rootFromJSON:libJsons[i]];
        NSString* theirs = [root isKindOfClass:[NSDictionary class]] ? root[@"stdState"] : nil;
        if (![theirs isKindOfClass:[NSString class]] || [theirs hasPrefix:@"@"] || [libPaths[i] isEqualToString:boundPath])
            continue;
        NSString* why = stdLibsRefusal(boundRoot, boundPath, root, libPaths[i]);
        if (why)
            {
            fputs(why.UTF8String, stderr);
            return NO;
            }
        }
    NSSet<NSString*>* boundStateNames = bound.count ? stdStateNamesIn(ast, bound) : [NSSet set];
    // …and the error in flight (#1438): a throw in the library sets it, and
    // the client's call tests it after the call.
    if (bound.count)
        boundStateNames = [boundStateNames setByAddingObject:@"__xtc_inflight_err"];
    // The library side: every other standard-library file it was built with.
    NSSet<NSString*>* exportNames = [NSSet set];
    if (libraryBuild)
        {
        NSMutableSet<NSString*>* own = [NSMutableSet set];
        NSMutableArray<NSString*>* names = [preludeNames mutableCopy];
        for (NSString* p in _preludeFiles)
            if (![bound containsObject:p])
                [own addObject:p];
        for (NSString* p in _stdlibFiles)
            {
            // libRuntime's files for plugin hosts and their plugins are hashed
            // apart (#1853): its stdState is what its other clients match.
            if (![_preludeFiles containsObject:p] && !_sharedStdlibFiles[p])
                [names addObject:_stdlibFiles[p]];
            if (![bound containsObject:p])
                [own addObject:p];
            }
        // A library that bound its state to another one has none of its own:
        // it names the owner (`@libA.dylib`), and a client of it alone imports
        // that library too and binds to it (importsWithStateOwners). Without
        // this such a client kept its own copy. As the port.
        if (!bound.count)
            {
            _stdStateHash = stdStateHashOf(names, dirs);
            _stdStateHashes = stdFileHashes(names, dirs);
            // …and those files: their hash, and each one's in stdHashes. As
            // the port.
            if (_options.runtimeMembersFile.length && _sharedStdlibFiles.count)
                {
                NSArray<NSString*>* sh = [[NSSet setWithArray:_sharedStdlibFiles.allValues].allObjects
                                          sortedArrayUsingSelector:@selector(compare:)];
                _sharedStateHash = stdStateHashOf(sh, dirs);
                NSMutableDictionary* all = [_stdStateHashes mutableCopy] ?: [NSMutableDictionary dictionary];
                [all addEntriesFromDictionary:stdFileHashes(sh, dirs)];
                _stdStateHashes = [all copy];
                }
            }
        else
            {
            // …and, when it was built with standard-library files beyond its
            // owner's, a hash of those, which a client binds to it (#1649).
            NSMutableArray<NSString*>* imps = [NSMutableArray array];
            for (NSString* p in _stdlibFiles)
                if (![_preludeFiles containsObject:p])
                    [imps addObject:_stdlibFiles[p]];
            NSArray<NSString*>* mine = stdOwnNames(imps, boundNames);
            _stdStateHash = [@"@" stringByAppendingString:boundLib ?: @""];
            if (boundLib && mine.count)
                {
                _stdStateHash = [NSString stringWithFormat:@"%@:%@", _stdStateHash, stdStateHashOf(mine, dirs)];
                _stdStateHashes = stdFileHashes(mine, dirs);
                }
            }
        exportNames = [stdStateNamesIn(ast, own) setByAddingObject:@"__xtc_inflight_err"];
        _bindableFiles = [own copy];
        // …and the state of the standard-library files it PROVIDES: another
        // library built on its own may provide the same file, and the process
        // should hold one copy (#1696). As the port.
        NSMutableSet<NSString*>* provFiles = [NSMutableSet set];
        // On the targets that share it so far. As the port.
        for (NSString* n in XTSharesLibStdState(_options.effectiveTarget) ? _providedFiles : @[])
            {
            NSString* p = stdlibPathOf(n, dirs);
            if (p && ![bound containsObject:p])
                [provFiles addObject:p];
            }
        exportNames = [exportNames setByAddingObjectsFromSet:stdStateNamesIn(ast, provFiles)];
        }
    // Before lowering: the decision, and the state it shares with another
    // image, whose static-init guards the lowering gives the threaded
    // protocol (#1696). The state is marked after it.
    if (!mod)
        {
        // On the targets that share state (XTSharesStdState). As the port.
        BOOL shares = XTSharesStdState(_options.effectiveTarget);
        [XTIRLowering setSharedStatics:shares ? [boundStateNames setByAddingObjectsFromSet:exportNames] : nil];
        return YES;
        }
    // A library exports its public globals (#1635), the ones its interface
    // records: a zero-initialised one too, which is otherwise a common symbol
    // no export list names. As the port.
    // Every module with an interface (a library, or an object, -c) defines
    // the load-time checks below, so its clients' references resolve when
    // objects are linked too.
    BOOL emitsIface = libraryBuild || _options.compileOnly || _options.emitIface;
    NSSet<NSString*>* publicGlobals = emitsIface
        ? [XTInterfaceSerializer publicGlobalNamesIn:ast excludeFiles:self.preludeFiles stdlibFiles:self.stdlibFiles]
        : [NSSet set];
    for (XTIRSymbol* sym in mod.symbols)
        {
        BOOL vtab = sym.kind == XTIRSymbolKindVTable;
        if ((sym.kind != XTIRSymbolKindDataGlobal && !vtab) || sym.taskLocal)
            continue;
        if ([boundStateNames containsObject:sym.name])
            {
            sym.isExternalGlobal = YES;
            if (!vtab)
                sym.initialBytes = nil;
            // wasm32 reaches it through the library's __addr_ getter, imported
            // from the library's package, as an imported class's vtable is.
            NSString* symPkg = boundPkgOf[sym.name] ?: boundPkg;
            if (symPkg.length)
                {
                NSMutableDictionary* a = [sym.attributes mutableCopy] ?: [NSMutableDictionary dictionary];
                a[[@"pkg_" stringByAppendingString:symPkg]] = @YES;
                sym.attributes = a;
                }
            // win64 through its import-table slot (`dllimport`): only this
            // state, not every extern global (a C path's data defined in
            // clang's object is linked, and has no slot).
            if (_options.useWin64Backend)
                {
                NSMutableDictionary* a = [sym.attributes mutableCopy] ?: [NSMutableDictionary dictionary];
                a[@"dllimport"] = @YES;
                sym.attributes = a;
                }
            }
        else if ([exportNames containsObject:sym.name]
                 || (libraryBuild && !vtab && !sym.isExternalGlobal && [publicGlobals containsObject:sym.name]))
            {
            NSMutableDictionary* a = [sym.attributes mutableCopy] ?: [NSMutableDictionary dictionary];
            a[@"exported"] = @YES;
            // Shared with every other library that carries it: on Mach-O a
            // weak definition, used through the GOT, so dyld binds every
            // image's uses to one copy (#1696). As the port. Only that
            // state: a public global of the library's own stays its own.
            if ([exportNames containsObject:sym.name] && XTSharesLibStdState(_options.effectiveTarget))
                a[@"interpose"] = @YES;
            sym.attributes = a;
            }
        // …and a unit reaches a library's public globals on win64 through
        // their import-table slots (#1635): the program's own matching
        // `extern` stands for one. As the port.
        else if (!vtab && sym.isExternalGlobal && _options.useWin64Backend
                 && ![_objImportNames containsObject:sym.name]
                 && ([_libGlobals containsObject:sym.name] || [sym.name hasPrefix:@"__xcc_global_abi_"]
                     || [sym.name hasPrefix:@"__xcc_class_layout_"]))
            {
            NSMutableDictionary* a = [sym.attributes mutableCopy] ?: [NSMutableDictionary dictionary];
            a[@"dllimport"] = @YES;
            sym.attributes = a;
            }
        }
    // Each public global's load-time check (#1635): a byte the library exports
    // under a name hashing the global's type as its interface spells it, which
    // a client that names the global refers to (injectGlobalAbi). Added after
    // sema has sized an unsized array, so the spelling is the interface's. As
    // the port.
    if (emitsIface && (_options.useArm64Backend || _options.useX86_64Backend || _options.useWin64Backend
                       || _options.useWasm32Backend))
        {
        NSMutableSet<NSString*>* stamped = [NSMutableSet set];
        for (XTASTNode* d in ast.declarations)
            {
            if (![d isKindOfClass:[XTVariableDeclNode class]])
                continue;
            XTVariableDeclNode* v = (XTVariableDeclNode*)d;
            if (![publicGlobals containsObject:v.varName] || [stamped containsObject:v.varName])
                continue;
            [stamped addObject:v.varName];
            NSString* stamp = [XTInterfaceImporter globalAbiSymbol:v.varName
                                                              type:[XTInterfaceSerializer globalTypeSpelling:v]];
            XTIRSymbol* st = [XTIRSymbol dataGlobalWithName:stamp
                                                       type:[XTIRType u8Type]
                                                   volatile:NO
                                                    escapes:YES
                                                  taskLocal:NO];
            uint8_t one = 1;
            st.initialBytes = [NSData dataWithBytes:&one length:1];
            st.attributes = @{@"cloaked" : @NO, @"banked" : @NO, @"exported" : @YES};
            [mod addSymbol:st];
            }
        // Each exported class's layout check (#1784): a byte under the name
        // classLayoutSymbolsFromRoot gives it from this library's interface,
        // which a client that names the class refers to. As the port, which
        // reads the interface it writes after the lowering.
        NSString* json = [XTInterfaceSerializer jsonForProgram:ast
                                                 protocolSlots:self.protocolSlots
                                                   methodSlots:self.virtualMethodSlots
                                                      cImports:self.cLibraryImports
                                                  excludeFiles:self.preludeFiles
                                                    classTable:self.classTableSymbol
                                                   stdlibFiles:self.stdlibFiles
                                                      stdState:nil
                                                     stdHashes:nil
                                                       defines:nil];
        NSDictionary* root = json ? [XTInterfaceImporter rootFromJSON:json] : nil;
        // libRuntime also defines those of the classes it carries (its
        // interface's `bindable` records), which a C or C++ object compiled
        // for libRuntimeSupport refers to (#1782). As the port.
        BOOL libRuntime = _options.runtimeMembersFile.length && ![XTInterfaceAbiId isEqualToString:@"RuntimeSupport"];
        if (libRuntime && json.length && _bindableFiles.count)
            {
            NSString* bj = [XTInterfaceSerializer json:json withBindable:_bindableFiles program:ast];
            NSDictionary* broot = bj ? [XTInterfaceImporter rootFromJSON:bj] : nil;
            if (broot)
                root = broot;
            }
        NSDictionary<NSString*, NSString*>* stamps = libRuntime ? [XTInterfaceImporter runtimeLayoutSymbolsFromRoot:root]
                                                                : [XTInterfaceImporter classLayoutSymbolsFromRoot:root];
        for (NSString* cn in [stamps.allKeys sortedArrayUsingSelector:@selector(compare:)])
            {
            XTIRSymbol* st = [XTIRSymbol dataGlobalWithName:stamps[cn]
                                                       type:[XTIRType u8Type]
                                                   volatile:NO
                                                    escapes:YES
                                                  taskLocal:NO];
            uint8_t one = 1;
            st.initialBytes = [NSData dataWithBytes:&one length:1];
            st.attributes = @{@"cloaked" : @NO, @"banked" : @NO, @"exported" : @YES};
            [mod addSymbol:st];
            }
        }
    return YES;
    }

- (instancetype)initWithOptions:(XTCommandLineOptions*)options
    {
    self = [super init];
    if (self)
        {
        _options = options;
        _neededLibraryPaths = @[];
        _diagnostics = [[XTDiagnosticEngine alloc] init];
        for (NSString* cat in options.suppressedWarnings)
            {
            XTWarningCategory c = XTWarningCategoryFromName(cat);
            if (c != XTWarnNone)
                [_diagnostics suppressWarningCategory:c];
            }
        // par-auto is opt-in (-Wpar-auto): what --par-style=auto wrapped or
        // demoted is useful to see once, and noise in every build after.
        if (!options.warnParAuto)
            [_diagnostics suppressWarningCategory:XTWarnParAuto];
        // par-fields too (-Wpar-fields, #146): a report, not a problem.
        if (!options.warnParFields)
            [_diagnostics suppressWarningCategory:XTWarnParFields];
        }
    return self;
    }

// The support tree. One resolver for every binary — this used to be a private
// copy of the search, which meant the driver and its subprocesses could each
// decide a different tree was authoritative.
- (nullable NSString*)resolveSupportRoot
    {
    return [XTCommandLineOptions resolveSupportRoot:_options.xtcHome];
    }

// Build the preprocessor include-path list. -I paths win, then the
// platform-specific lib (support/<plat>/lib/) and finally the
// architecture-neutral generic lib (support/generic/lib/). On arm64 the
// platform is "arm64"; for 6502 targets it's whatever the memory model
// reports (atari, c64, …).
- (NSArray<NSString*>*)resolveIncludePaths
    {
    NSMutableArray* paths = [NSMutableArray arrayWithArray:_options.includePaths];
    NSFileManager* fmgr = [NSFileManager defaultManager];
    NSString* support = [self resolveSupportRoot];
    NSString* plat = _options.m68kPlatform
                         ? @"atarist"
                         : (_options.useWin64Backend
                                ? @"win64"
                                : (_options.useX86_64Backend
                                       ? @"x86_64"
                                       : (_options.useWasm32Backend
                                              ? @"wasm32"
                                              : (_options.useArm9Backend
                                                     ? @"arm9"
                                                     : (_options.useArm64Backend
                                                            ? @"arm64"
                                                            : (_options.memoryModel.platform ?: @"atari"))))));
    if (support)
        {
        // win64 shares the x86-64 native library tree (same ISA, libc-backed) —
        // search its own dir first (for any future OS-specific override), then
        // fall through to x86_64's. Every other platform is a single dir.
        // iOS: its own layer first (support/ios/lib — the Platform.xc
        // prelude), then the arm64 tree it shares the ISA and runtime with.
        // The row's chain (the target table); 6502's is its layout's platform.
        NSArray<NSString*>* rowChain = _options.effectiveTarget.supportChain;
        NSArray<NSString*>* platDirs = rowChain.count ? rowChain : @[ plat ];
        for (NSString* pd in platDirs)
            {
            NSString* platLib = [support stringByAppendingPathComponent:
                                             [NSString stringWithFormat:@"%@/lib", pd]];
            if ([fmgr fileExistsAtPath:platLib])
                [paths addObject:platLib];
            }
        NSString* genericLib = [support stringByAppendingPathComponent:@"generic/lib"];
        if ([fmgr fileExistsAtPath:genericLib])
            [paths addObject:genericLib];
        // The Crypto framework's files the standard library compiles in
        // (#1794: SHA-1, SHA-256, SHA-512, Ed25519, SecureRandom): an
        // install's <support>/crypto/lib, else frameworks/crypto/lib beside
        // the compiler in a source checkout. Not a search path: only
        // standard-library files search it (the preprocessor's
        // stdlibOnlyPaths). A program's own `#import "Sha256.xc"` finds
        // generic/lib's file of that name instead, an error that says to use
        // the framework.
        NSString* cryptoLib = [support stringByAppendingString:@"/crypto/lib"];
        if (![fmgr fileExistsAtPath:cryptoLib])
            cryptoLib = [support stringByAppendingString:@"/../../frameworks/crypto/lib"];
        _cryptoLibDir = [fmgr fileExistsAtPath:cryptoLib] ? cryptoLib : nil;

        // win64: `#import <kernel32/user32/gdi32>` normally resolves to the mingw
        // sysroot's import libraries, which ALSO makes the linker auto-link them.
        // Bundled interface stubs would shadow that — a program using a system
        // DLL would then compile but fail to link (undefined GetStockObject &c.).
        // So the stubs are searched ONLY when the mingw sysroot is ABSENT (a
        // non-Mac host, or a Mac without the win64 toolchain), where there is no
        // mingw to shadow and the self-hosted PE writer supplies the imports via
        // its own import table instead.
        if (_options.useWin64Backend)
            {
            const char* tc = getenv("XTC_WIN64_TOOLCHAIN");
            NSString* mingw = [(tc ? @(tc) : @"/opt/clang/win64")
                stringByAppendingPathComponent:@"x86_64-w64-mingw32/lib"];
            if (![fmgr fileExistsAtPath:mingw])
                {
                NSString* shIface = [support stringByAppendingPathComponent:@"win64/selfhost-iface"];
                if ([fmgr fileExistsAtPath:shIface])
                    [paths addObject:shIface];
                }
            }
        }
    if (_options.verbose)
        {
        fprintf(stderr, "xcc: platform: %s\n", plat.UTF8String);
        fprintf(stderr, "xcc: include search paths:\n");
        if (paths.count == 0)
            fprintf(stderr, "xcc:   (none)\n");
        else
            for (NSString* p in paths)
                fprintf(stderr, "xcc:   %s\n", p.UTF8String);
        }
    return paths;
    }

// ── Shared-library metadata imports ──────────────────────────────────────
// `#import <GEM>` that resolved to libGEM.so (not a source file) records the
// .so path in the preprocessor; we read each via the DWARF reader and bring
// its types + signatures into scope. See docs/OS/library-imports.md.

// Library search dirs: the user's -L plus the platform's lib dir under the
// support root (the cross-build sysroot), so the shipped .so's are found
// without an explicit -L for the default install.
// `/…/libGEM.so` -> `GEM`, the name the source spelled in `#import <GEM>`.
static NSString* cLibraryNameFromPath(NSString* path)
    {
    NSString* base = path.lastPathComponent.stringByDeletingPathExtension;
    if ([base hasPrefix:@"lib"])
        base = [base substringFromIndex:3];
    return base;
    }

- (nullable NSString*)resolveCLibraryNamed:(NSString*)name
    {
    NSFileManager* fm = [NSFileManager defaultManager];
    NSArray<NSString*>* exts = @[ @"dylib", @"so" ]; // macOS host first, then ELF
    for (NSString* dir in [self resolveLibraryPaths])
        {
        for (NSString* ext in exts)
            {
            NSString* p = [[dir stringByAppendingPathComponent:
                                    [NSString stringWithFormat:@"lib%@.%@", name, ext]] stringByStandardizingPath];
            if ([fm fileExistsAtPath:p])
                return p;
            }
        }
    return nil;
    }

// YES if a `Platform.xc` exists on the include search path — gates the implicit
// platform prelude so targets without one (or a bare tree) simply skip it rather
// than failing every compile on a missing include.
// The par runtime is in this target's standard library (the include dirs
// the driver appended after the user's).
/****************************************************************************\
|* Whether the unit is parsed again with something more, which this sets;
|* every start-again after the parse comes through here (#1880). Only a parse
|* that succeeded starts again: a failed one that did lost its errors to the
|* second pass (the port's auto import built a par block without Par.xc). A
|* new start-again goes below the gate. As the port (wantsAnotherPass).
\****************************************************************************/
- (BOOL)wantsAnotherPass:(XTParser*)parser ast:(nullable XTProgramNode*)ast
    {
    if (!ast || _diagnostics.hasFatalError)
        return NO;
    // --par-style=auto found a loop to make a block of in a program that did
    // not import the par runtime: import it. Only then, so a program with
    // nothing to wrap does not pay for the runtime (3 s and 380 KB for a
    // small one), and only where the target has it.
    if (parser.parAutoWantsRuntime && !_parAutoImport && !_parAutoDemoted && [self parRuntimeAvailable])
        {
        _parAutoImport = YES;
        return YES;
        }
    // A grid block that may be a matrix product: PAR_MATMUL 1, so the GPU
    // runtimes compile their tiled kernel in.
    if (parser.parMatMulSeen && !_parMatmul)
        {
        _parMatmul = YES;
        return YES;
        }
    // A tensor type: its classes stand on TensorStorage.xc.
    if (parser.tensorNames.count && !_tensorImport)
        {
        _tensorImport = YES;
        return YES;
        }
    // A secret: Memory.xc, for the wipes (#1605).
    if (parser.secretSeen && !_secretImport)
        {
        _secretImport = YES;
        return YES;
        }
    return NO;
    }

- (BOOL)parRuntimeAvailable
    {
    NSFileManager* fm = [NSFileManager defaultManager];
    NSArray<NSString*>* inc = [self resolveIncludePaths];
    for (NSUInteger i = _options.includePaths.count; i < inc.count; i++)
        if ([fm fileExistsAtPath:[inc[i] stringByAppendingPathComponent:@"Par.xc"]])
            return YES;
    return NO;
    }

- (BOOL)resolvePlatformPrelude
    {
    NSFileManager* fm = [NSFileManager defaultManager];
    for (NSString* dir in [self resolveIncludePaths])
        if ([fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"Platform.xc"]])
            return YES;
    return NO;
    }

// The third-party library roots, in order: XCC_3P (tests, unusual layouts);
// the install's own <home>/3p (an install at /mnt/compilers/xcc has
// /mnt/compilers/xcc/3p); its sibling <home>/../3p (/opt/xcc/<version> ->
// /opt/xcc/3p: make install's prune walks only lib/xc and an upgrade replaces
// only the versioned root, so 3p content survives both); then the OS's
// standard place, /opt/xcc/3p (Windows: %ProgramFiles%\xcc\3p). Owner
// 2026-10-29: both the standard place and the compiler's own relative path.
// Each root once; the port's resolve is the same.
- (NSArray<NSString*>*)resolveThirdPartyRoots
    {
    NSMutableArray<NSString*>* roots = [NSMutableArray array];
    NSFileManager* fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    const char* env = getenv("XCC_3P");
    if (env && *env)
        {
        NSString* p = [@(env) stringByStandardizingPath];
        if ([fm fileExistsAtPath:p isDirectory:&isDir] && isDir)
            [roots addObject:p];
        }
    // Derive the compiler home from the support root (which self-resolves
    // relative to the binary when no -H is given): an install's support is
    // <home>/lib/xc, an in-tree build's is <home>/support. 3p is then the
    // home's SIBLING.
    NSString* support = [self resolveSupportRoot];
    if (support.length)
        {
        NSString* home = [support hasSuffix:@"/lib/xc"]
                             ? [[support stringByDeletingLastPathComponent] stringByDeletingLastPathComponent]
                             : [support stringByDeletingLastPathComponent];
        for (NSString* rel in @[ @"3p", @"../3p" ])
            {
            NSString* p = [[home stringByAppendingPathComponent:rel] stringByStandardizingPath];
            if ([fm fileExistsAtPath:p isDirectory:&isDir] && isDir && ![roots containsObject:p])
                [roots addObject:p];
            }
        }
#if defined(_WIN32)
    const char* pf = getenv("ProgramFiles");
    NSString* standard = pf && *pf ? [[@(pf) stringByAppendingPathComponent:@"xcc"] stringByAppendingPathComponent:@"3p"] : nil;
#else
    NSString* standard = @"/opt/xcc/3p";
#endif
    if (standard && [fm fileExistsAtPath:standard isDirectory:&isDir] && isDir && ![roots containsObject:standard])
        [roots addObject:standard];
    return roots;
    }

- (NSArray<NSString*>*)resolveLibraryPaths
    {
    NSMutableArray<NSString*>* paths = [NSMutableArray arrayWithArray:_options.libraryPaths];
    NSString* support = [self resolveSupportRoot];
    NSString* plat = _options.useWin64Backend    ? @"win64"
                     : _options.useX86_64Backend ? @"x86_64"
                     : _options.useWasm32Backend ? @"wasm32"
                     : _options.useArm9Backend   ? @"arm9"
                     : _options.useArm64Backend  ? @"arm64"
                     : _options.m68kPlatform     ? @"atarist"
                                                 : (_options.memoryModel.platform ?: @"atari");
    if (support)
        {
        // win64 shares x86_64's native library tree (see resolveIncludePaths).
        // iOS: its own layer first (support/ios/lib — the Platform.xc
        // prelude), then the arm64 tree it shares the ISA and runtime with.
        // The row's chain (the target table); 6502's is its layout's platform.
        NSArray<NSString*>* rowChain = _options.effectiveTarget.supportChain;
        NSArray<NSString*>* platDirs = rowChain.count ? rowChain : @[ plat ];
        for (NSString* pd in platDirs)
            [paths addObject:[support stringByAppendingPathComponent:
                                          [NSString stringWithFormat:@"%@/lib", pd]]];
        }
    // win64: the mingw sysroot lib dir holds the Win32 system import libraries
    // (libuser32.a, libgdi32.a, …), so `#import <user32>` links the real Windows
    // API. Toolchain root from $XTC_WIN64_TOOLCHAIN (default /opt/clang/win64).
    if (_options.useWin64Backend)
        {
        const char* tc = getenv("XTC_WIN64_TOOLCHAIN");
        NSString* root = tc ? @(tc) : @"/opt/clang/win64";
        [paths addObject:[root stringByAppendingPathComponent:@"x86_64-w64-mingw32/lib"]];
        }
    return paths;
    }

// Locate the platform's `libc.so` in the library search dirs, so a target with a
// real libc can auto-import it (no `#import <c>` in source). nil if absent — a
// platform without a libc (the 6502) simply never gets one.
- (nullable NSString*)resolveLibcLibrary
    {
    NSFileManager* fm = [NSFileManager defaultManager];
    for (NSString* dir in [self resolveLibraryPaths])
        {
        NSString* p = [[dir stringByAppendingPathComponent:@"libc.so"] stringByStandardizingPath];
        if ([fm fileExistsAtPath:p])
            return p;
        }
    return nil;
    }

// The target's native pointer width — used so the DWARF reader reconstructs
// struct padding that reproduces the C offsets at the BACKEND's widths.
- (NSUInteger)targetPointerWidth
    {
    if (_options.useX86_64Backend)
        return 8; // x86-64 LP64
    if (_options.useWin64Backend)
        return 8; // x86-64 Windows LLP64 (pointers still 8)
    if (_options.useWasm32Backend)
        return 4; // wasm32 linear memory
    if (_options.useArm9Backend)
        return 4; // AArch32
    if (_options.useArm64Backend)
        return 8; // host LP64
    if (_options.m68kPlatform)
        return 4; // 68k
    return 2;     // 6502 front-end default
    }

// An anonymous aggregate (a C union or unnamed struct inside another) has a
// DWARF-generated name like `$anon_582569`, which is not an xtc identifier.
// It gets a synthetic one, and its declaration is emitted alongside — the
// name never reaches the IR, only the layout does.
static NSString* XTAnonName(NSString* disp)
    {
    return [@"__xtc_anon_" stringByAppendingString:
                               [disp substringFromIndex:[disp rangeOfString:@"_"].location + 1]];
    }

// The xtc spelling of an imported type, queueing any anonymous aggregate it
// names into `pending` so the caller emits a declaration for that too.
static NSString* XTTypeSpelling(XTType* t, NSMutableDictionary<NSString*, XTType*>* pending)
    {
    NSString* d = t.displayName;
    // A C function pointer has no source spelling that survives to the IR: the
    // original lowers the FUNCTION type itself to `Void` and each `@` on top of
    // it to one pointer level, so `i32(void@,void@)@@` is `void@@`. Read off the
    // original's own IR, not chosen — calling through the field is not the
    // point, occupying the right slot is. The suffix has to be carried across:
    // a pointer TO a function pointer is one level deeper.
    if ([d rangeOfString:@"("].location != NSNotFound)
        {
        NSRange close = [d rangeOfString:@")" options:NSBackwardsSearch];
        NSString* stars = close.location == NSNotFound
                              ? @"@"
                              : [d substringFromIndex:close.location + 1];
        return [@"void" stringByAppendingString:stars];
        }
    if ([d rangeOfString:@"$anon"].location == NSNotFound)
        return d;

    // `$anon_N`, `$anon_N@`, … — rename the head, keep the pointer suffix.
    NSUInteger cut = d.length;
    for (NSUInteger i = 0; i < d.length; i++)
        {
        unichar c = [d characterAtIndex:i];
        if (c == '@' || c == '[')
            {
            cut = i;
            break;
            }
        }
    NSString* head = [d substringToIndex:cut];
    XTType* bare = t;
    while ([bare isKindOfClass:[XTPointerType class]])
        bare = ((XTPointerType*)bare).pointeeType;
    if ([bare isKindOfClass:[XTStructType class]])
        pending[head] = bare;
    return [XTAnonName(head) stringByAppendingString:[d substringFromIndex:cut]];
    }

// One field of an imported struct, spelled as xtc source.
static NSString* XTFieldSpelling(XTStructField* f,
                                 NSMutableDictionary<NSString*, XTType*>* pending)
    {
    XTType* t = f.fieldType;
    if ([t isKindOfClass:[XTArrayType class]])
        {
        XTArrayType* a = (XTArrayType*)t;
        if ([a.elementType isKindOfClass:[XTArrayType class]])
            return nil;
        return [NSString stringWithFormat:@"%@ %@[%lu]",
                                          XTTypeSpelling(a.elementType, pending),
                                          f.fieldName, (unsigned long)a.elementCount];
        }
    return [NSString stringWithFormat:@"%@ %@", XTTypeSpelling(t, pending), f.fieldName];
    }

// `struct <name> { … }` for one imported aggregate, or nil if a field defeats
// the spelling (a nested array-of-array). Anonymous members it names are added
// to `pending` for the caller to emit in turn.
static NSString* XTStructDeclaration(NSString* name, XTStructType* st,
                                     NSMutableDictionary<NSString*, XTType*>* pending)
    {
    NSMutableArray<NSString*>* fs = [NSMutableArray array];
    for (XTStructField* f in st.fields)
        {
        NSString* sp = XTFieldSpelling(f, pending);
        if (!sp)
            return nil;
        [fs addObject:[NSString stringWithFormat:@"    %@;", sp]];
        }
    // A zero-field struct is legitimate — an OPAQUE C type the DWARF declares
    // but never defines (`__locale_t`). The original lays it out as size=0, and
    // `struct X { }` reproduces that.
    return [NSString stringWithFormat:@"struct %@\n{\n%@%@}", name,
                                      [fs componentsJoinedByString:@"\n"], fs.count ? @"\n" : @""];
    }

// --dump-c-iface: the auto-imported C interface, printed as xtc source. See
// the header for why it exists; `selfhost/tools/gen-c-iface.sh` turns it into
// `support/<plat>/selfhost-iface/c.xc`.
- (int)dumpCInterfaceDeclarations
    {
    NSString* libc = [self resolveLibcLibrary];
    if (!libc)
        {
        fprintf(stderr, "xcc-fe: --dump-c-iface: no libc.so on the library "
                        "search path — pass -L <loader build dir>\n");
        return 1;
        }
    NSArray<XTDwarfInterface*>* ifaces = [self readMetadataImports:@[ libc ]];
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    NSMutableArray<NSString*>* lines = [NSMutableArray array];
    for (XTDwarfInterface* iface in ifaces)
        {
        for (XTDwarfFunction* fn in iface.functions)
            {
            if ([seen containsObject:fn.name])
                continue;
            [seen addObject:fn.name];
            NSMutableArray<NSString*>* ps = [NSMutableArray array];
            for (NSUInteger i = 0; i < fn.paramTypes.count; i++)
                {
                NSString* pn = (i < fn.paramNames.count && fn.paramNames[i].length)
                                   ? fn.paramNames[i]
                                   : [NSString stringWithFormat:@"a%lu", (unsigned long)i];
                [ps addObject:[NSString stringWithFormat:@"%@ %@",
                                                         fn.paramTypes[i].displayName, pn]];
                }
            if (fn.isVarArgs)
                [ps addObject:@"..."];
            [lines addObject:[NSString stringWithFormat:@"%@ %@(%@);",
                                                        fn.returnType.displayName, fn.name,
                                                        ps.count ? [ps componentsJoinedByString:@", "] : @"void"]];
            }
        }
    // The struct types those functions name. A struct whose fields the language
    // cannot spell is printed as a comment instead — the generator drops every
    // function that mentions it, because a guessed layout is worse than a
    // missing declaration.
    NSMutableArray<NSString*>* structs = [NSMutableArray array];
    NSMutableDictionary<NSString*, XTType*>* pending = [NSMutableDictionary dictionary];
    for (XTDwarfInterface* iface in ifaces)
        {
        NSArray<NSString*>* names =
            [iface.types.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for (NSString* nm in names)
            {
            XTType* t = iface.types[nm];
            if (![t isKindOfClass:[XTStructType class]])
                continue;
            NSString* decl = XTStructDeclaration(nm, (XTStructType*)t, pending);
            [structs addObject:decl ?: [NSString stringWithFormat:@"// struct %@: not spellable in xtc", nm]];
            }
        }
    // The anonymous members those declarations named, and any they name in
    // turn — the queue grows while it is drained.
    NSMutableSet<NSString*>* done = [NSMutableSet set];
    while (YES)
        {
        NSString* key = nil;
        for (NSString* k in [pending.allKeys sortedArrayUsingSelector:@selector(compare:)])
            if (![done containsObject:k])
                {
                key = k;
                break;
                }
        if (!key)
            break;
        [done addObject:key];
        NSString* decl = XTStructDeclaration(XTAnonName(key),
                                             (XTStructType*)pending[key], pending);
        [structs addObject:decl ?: [NSString stringWithFormat:@"// struct %@: not spellable in xtc", XTAnonName(key)]];
        }
    for (NSString* l in structs)
        puts(l.UTF8String);
    for (NSString* l in lines)
        puts(l.UTF8String);
    return 0;
    }

- (NSArray<XTDwarfInterface*>*)readMetadataImports:(NSArray<NSString*>*)paths
    {
    if (paths.count == 0)
        return @[];
    NSUInteger pw = [self targetPointerWidth];
    NSMutableArray<XTDwarfInterface*>* out = [NSMutableArray array];
    for (NSString* p in paths)
        {
        NSError* err = nil;
        XTDwarfInterface* iface = [XTDwarfReader readInterfaceFromPath:p
                                                    targetPointerWidth:pw
                                                                 error:&err];
        if (!iface)
            {
            // A Windows import library (mingw's libuser32.a, libcomctl32.a, …) is a
            // COFF archive that carries no DWARF BY DESIGN: it exists so the DLL
            // lands on the link line, and the caller declares the prototypes itself.
            // Failing to read metadata from one is the expected case, not a fault —
            // warning about it sends people chasing a link failure that isn't
            // happening, so say it only under -V.
            BOOL win64ImportLib = _options.useWin64Backend &&
                                  [p.pathExtension isEqualToString:@"a"];
            if (!win64ImportLib)
                {
                fprintf(stderr, "xcc: warning: cannot read library metadata from '%s': %s\n",
                        p.UTF8String, err.localizedDescription.UTF8String ?: "unknown error");
                }
            else if (_options.verbose)
                {
                fprintf(stderr, "xcc: note: '%s' is a Win32 import library (no DWARF); "
                                "linked by name, declare its prototypes in source\n",
                        p.UTF8String);
                }
            continue;
            }
        if (iface.functions.count == 0 && iface.types.count == 0 &&
            ![_noDebugInfoWarned containsObject:p])
            {
            if (!_noDebugInfoWarned)
                _noDebugInfoWarned = [NSMutableSet set];
            [_noDebugInfoWarned addObject:p];
            // A stripped C library, with no separate debug file either (see
            // XTDwarfReader's locateElfDebugFileFor:): every call into it
            // would otherwise fail on its own as an undeclared function.
            fprintf(stderr, "xcc: warning: '%s' has no debug information, in the file or in a "
                            "separate debug file, so its functions and types are unknown and a call "
                            "to one needs a declaration; install the library's debug package "
                            "(-dbgsym, -debuginfo) or set XCC_DEBUG_DIR to where its debug files are\n",
                    p.UTF8String);
            }
        [out addObject:iface];
        }
    return out;
    }

// Register imported struct/enum types BEFORE parsing so user source can name
// them (`MFDB m;`). Built-ins win (never clobbered); the parser's forward-ref
// pre-scan then skips any name already present, so these stay authoritative
// for the import while user types still register under their own names.
- (void)injectImportedTypes:(NSArray<XTDwarfInterface*>*)ifaces
              intoTypeTable:(XTTypeTable*)tt
    {
    for (XTDwarfInterface* iface in ifaces)
        {
        [iface.types enumerateKeysAndObjectsUsingBlock:^(NSString* name, XTType* type, BOOL* stop) {
          if (![tt isTypeName:name])
              [tt registerType:type forName:name];
        }];
        }
    }

/****************************************************************************\
|* Make a C library's enum constants usable as bare identifiers.
|*
|* `#import <GEM>` brought in structs and functions but NOT the enumerators of
|* an anonymous enum — and aes.h declares every constant that way:
|*
|*     enum { G_BOX = 20, ..., G_USERDEF = 24 };
|*     enum { OF_NONE = 0x00, ..., OF_HIDETREE = 0x80 };
|*
|* So `G_USERDEF`, `OF_HIDETREE`, `W_NAME` … were invisible and every binding
|* hand-mirrored them — duplication that silently drifts when the header changes.
|*
|* Synthesised as a single XTEnumDeclNode prepended to the program, which reuses
|* sema's existing enum pre-scan verbatim: it registers each member as a global
|* XTStorageClassConst symbol, exactly like a native `enum`. A constant the user
|* (or an earlier import) already defines is skipped, so a local definition wins
|* and imports never collide.
\****************************************************************************/
// Strip any type-prefix qualifiers ("weak:", "banked:", …) from a displayName,
// leaving the bare type spelling for a cast target ("weak:XGView@" → "XGView@").

// #9 conformance downcast: inject the runtime helper `_xtc_obj_conforms(obj, pid)`
// so a `(P@ ?)obj` cast can ask whether the object's dynamic class carries P's id.
// It walks obj → vtable → itable (the (protoId,&table) list this class emits when
// sVtableConforms/sItableProtocols is on) and scans the ids — pure xtc, so the
// pointer-array stride is right on every backend. Injected only when the backend
// carries the conformance itable; the lowering rewrites the cast into a call here.
// Dead-function-elim drops it when no downcast uses it.
- (XTProgramNode*)injectConformanceHelper:(XTProgramNode*)ast typeTable:(XTTypeTable*)tt
                                    arm64:(BOOL)arm64
    {
    // Takes the object's ALREADY-VALIDATED vtable pointer: the caller reads obj[0]
    // and (with a full-width compare it can't do in xtc source — pointer compares
    // are 16-bit here) passes null when it is a non-vtable class's small class-id
    // or the object itself is null. Given a real vtable it reads the itable at slot
    // 1 and scans the (protoId, &table) pairs for `pid`.
    NSString* src =
        @"bool _xtc_obj_conforms(pointer vtbl, u32 pid) {\n"
        @"  if (vtbl == (pointer)0) { return false; }\n"
        @"  pointer* vp = (pointer*)vtbl;\n"
        @"  pointer itab = vp[1];\n" // vtable[1] = itable ptr (after parent link)
        @"  if (itab == (pointer)0) { return false; }\n"
        @"  pointer* ip = (pointer*)itab;\n"
        @"  i32 k = (i32)0;\n"
        @"  while (ip[k + k] != (pointer)0) {\n" // (protoId, &table) pairs; id at even index
        @"    if ((u32)ip[k + k] == pid) { return true; }\n"
        @"    k = k + (i32)1;\n"
        @"  }\n"
        @"  return false;\n"
        @"}\n";
    XTLexer* lexer = [[XTLexer alloc] initWithSource:src
                                            filename:@"<conformance-helper>"
                                         diagnostics:_diagnostics];
    NSArray<XTToken*>* toks = nil;
    toks = [lexer tokenise];
    XTParser* parser = [[XTParser alloc] initWithTokens:toks typeTable:tt diagnostics:_diagnostics];
    parser.defaultPointerPlacement = arm64 ? XTPointerPlacementMain : XTPointerPlacementHeap;
    // Loops become blocks only where a block has threads to run on: the
    // arm64, x86-64, win64 and wasm32 back ends. On xt6502, the Atari and
    // arm9 a block runs serially, and the lifting only moves the loop's code.
    // Mirrored in the port (Frontend).
    parser.parAuto = _options.parAuto && [_options effectiveTarget].threads;
#ifndef __APPLE__
    // An Apple target from another host: the par runtime it would import
    // needs the SDK's frameworks (Metal, CoreFoundation), which this host has
    // not, so its loops stay loops. Mirrored in the port.
    if ([_options.effectiveTarget.os isEqualToString:@"macos"] || [_options.effectiveTarget.os isEqualToString:@"ios"])
        parser.parAuto = NO;
#endif
    parser.parDeviceDefault = _options.parDeviceDefault;
    parser.parNoFuse = _options.noParFuse;
    parser.parNoChain = _options.noParChain;
    parser.webModules = _options.useWasm32Backend;
    parser.pluginAbi = _options.pluginAbi;
    parser.goalDefault = _goalDirective ? _goalDirective : _options.goalDefault;
    parser.libraryFiles = _libraryFiles;
    XTProgramNode* synth = nil;
    synth = [parser parse];
    if (!synth || _diagnostics.errorCount > 0)
        return ast;
    NSMutableArray<XTASTNode*>* decls = [ast.declarations mutableCopy];
    [decls addObjectsFromArray:synth.declarations];
    return [[XTProgramNode alloc] initWithDeclarations:decls location:ast.location];
    }

/****************************************************************************\
|* The class layout a library and its clients share (#1572). Each library
|* defines __xcc_class_abi_<generation>_<id>, its id (its name as built)
|* recorded in its interface, and each module that imports xc libraries holds
|* the address of every one's symbol, so the loader refuses a library of
|* another generation by name, per library. A library whose interface has no
|* id was built before there was one, and is refused here. Generation 2 is
|* xcc 1.1's layout (#1570). On wasm32 the library exports the symbol and the
|* app's loader checks every library for it before instantiating any, so the
|* app holds no reference. Mirrored in the port (Frontend.injectClassAbi).
\****************************************************************************/
static NSString* libraryAbiId(NSString* output)
    {
    if (!output.length)
        return nil;
    NSString* b = output.lastPathComponent;
    if ([b hasPrefix:@"lib"])
        b = [b substringFromIndex:3];
    NSRange dot = [b rangeOfString:@"."];
    if (dot.location != NSNotFound)
        b = [b substringToIndex:dot.location];
    NSMutableString* id = [NSMutableString string];
    const char* u = b.UTF8String;
    for (size_t i = 0; u[i]; i++)
        {
        char c = u[i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
        [id appendFormat:@"%c", ok ? c : '_'];
        }
    return id.length ? id : nil;
    }

/****************************************************************************\
|* A client's half of a public global's load-time check (#1635): for each
|* library global the unit's source names (an identifier token), an `extern`
|* of the symbol the library defines for it (globalAbiSymbol, from the type
|* the interface gives it) and a static reference to it, so the loader binds
|* it and refuses a library whose global changed type. Only the globals the
|* unit names: a change to another breaks nothing. On wasm32 the reference is
|* an import from the library's package. As the port's injectGlobalAbi.
\****************************************************************************/
- (nullable XTProgramNode*)injectGlobalAbi:(XTProgramNode*)ast
                                    tokens:(NSArray<XTToken*>*)tokens
                                  libJsons:(NSArray<NSString*>*)libJsons
                                  libPaths:(NSArray<NSString*>*)libPaths
                                 typeTable:(XTTypeTable*)tt
                                     arm64:(BOOL)arm64
    {
    NSString* cpu = [_options effectiveTarget].cpu;
    BOOL wasm = [cpu isEqualToString:@"wasm32"];
    if (!wasm && ![cpu isEqualToString:@"arm64"] && ![cpu isEqualToString:@"x86_64"])
        return ast;
    NSMutableSet<NSString*>* named = [NSMutableSet set];
    for (XTToken* t in tokens)
        if (t.type == XTTokenIdentifier && t.value)
            [named addObject:t.value];
    // The classes it names, and each one's ancestors, through every
    // interface: a class's check covers its own record, and its parent's
    // covers the parent's (classLayoutSig). As the port.
    NSMutableDictionary<NSString*, NSString*>* parents = [NSMutableDictionary dictionary];
    for (NSString* j in libJsons)
        {
        NSDictionary* r = [XTInterfaceImporter rootFromJSON:j];
        NSArray* cs = [r isKindOfClass:[NSDictionary class]] ? r[@"classes"] : nil;
        for (NSDictionary* c in ([cs isKindOfClass:[NSArray class]] ? cs : @[]))
            if ([c[@"name"] isKindOfClass:[NSString class]] && [c[@"name"] length]
                && [c[@"parent"] isKindOfClass:[NSString class]] && [c[@"parent"] length] && !parents[c[@"name"]])
                parents[c[@"name"]] = c[@"parent"];
        }
    NSMutableSet<NSString*>* classes = [NSMutableSet set];
    NSMutableArray<NSString*>* todo = [named.allObjects mutableCopy];
    while (todo.count)
        {
        NSString* c = todo.lastObject;
        [todo removeLastObject];
        if ([classes containsObject:c])
            continue;
        [classes addObject:c];
        if (parents[c] && ![classes containsObject:parents[c]])
            [todo addObject:parents[c]];
        }
    NSMutableSet<NSString*>* done = [NSMutableSet set];
    NSMutableSet<NSString*>* doneClasses = [NSMutableSet set];
    NSMutableArray<XTASTNode*>* added = [NSMutableArray array];
    for (NSUInteger li = 0; li < libJsons.count && li < libPaths.count; li++)
        {
        NSDictionary<NSString*, NSString*>* types = [XTInterfaceImporter globalTypesFromJSON:libJsons[li]];
        NSString* stem = libPaths[li].lastPathComponent;
        if ([stem hasPrefix:@"lib"])
            stem = [stem substringFromIndex:3];
        stem = stem.stringByDeletingPathExtension;
        // Each library global it names (#1635), then each library class (#1784).
        NSMutableArray<NSArray<NSString*>*>* refs = [NSMutableArray array];
        for (NSString* g in [types.allKeys sortedArrayUsingSelector:@selector(compare:)])
            if ([named containsObject:g] && ![done containsObject:g])
                {
                [done addObject:g];
                [refs addObject:@[ [XTInterfaceImporter globalAbiSymbol:g type:types[g]],
                                   [@"__xcc_gabi_ref_" stringByAppendingString:g] ]];
                }
        NSDictionary* root = [XTInterfaceImporter rootFromJSON:libJsons[li]];
        NSDictionary<NSString*, NSString*>* stamps = [XTInterfaceImporter classLayoutSymbolsFromRoot:root];
        for (NSString* c in [stamps.allKeys sortedArrayUsingSelector:@selector(compare:)])
            if ([classes containsObject:c] && ![doneClasses containsObject:c])
                {
                [doneClasses addObject:c];
                [refs addObject:@[ stamps[c], [@"__xcc_clay_ref_" stringByAppendingString:c] ]];
                }
        for (NSArray<NSString*>* r in refs)
            {
            NSString* sym = r[0];
            NSString* src = [NSString stringWithFormat:@"extern u8 %@;\nstatic pointer %@ = (pointer)&%@;\n",
                                                       sym, r[1], sym];
            XTLexer* lexer = [[XTLexer alloc] initWithSource:src filename:@"<library-abi>" diagnostics:_diagnostics];
            XTParser* parser = [[XTParser alloc] initWithTokens:[lexer tokenise] typeTable:tt diagnostics:_diagnostics];
            parser.defaultPointerPlacement = arm64 ? XTPointerPlacementMain : XTPointerPlacementHeap;
            XTProgramNode* synth = [parser parse];
            if (!synth || _diagnostics.errorCount > 0)
                return ast;
            for (XTASTNode* d in synth.declarations)
                if (wasm && [d isKindOfClass:[XTVariableDeclNode class]] && ((XTVariableDeclNode*)d).isExternalGlobal)
                    ((XTVariableDeclNode*)d).importPackage = stem;
            [added addObjectsFromArray:synth.declarations];
            }
        }
    if (!added.count)
        return ast;
    NSMutableArray<XTASTNode*>* decls = [ast.declarations mutableCopy];
    [decls addObjectsFromArray:added];
    return [[XTProgramNode alloc] initWithDeclarations:decls location:ast.location];
    }

- (nullable XTProgramNode*)injectClassAbi:(XTProgramNode*)ast
                                libraries:(NSArray<NSString*>*)libs
                                      ids:(NSArray<NSString*>*)ids
                                typeTable:(XTTypeTable*)tt
                                    arm64:(BOOL)arm64
    {
    NSString* cpu = [_options effectiveTarget].cpu;
    BOOL wasm = [cpu isEqualToString:@"wasm32"];
    if (!wasm && ![cpu isEqualToString:@"arm64"] && ![cpu isEqualToString:@"x86_64"])
        return ast;
    unsigned gen = 2;
    NSMutableString* src = [NSMutableString string];
    NSString* own = nil;
    if (_options.emitLib)
        {
        own = _options.classAbiId.length ? ([_options.classAbiId isEqualToString:@"-"] ? nil : _options.classAbiId)
                                         : libraryAbiId(_options.outputPath);
        if (own)
            {
            [src appendFormat:@"i32 __xcc_class_abi_%u_%@(void) { return (i32)%u; }\n", gen, own, gen];
            XTInterfaceAbiId = own;
            // libRuntime (--emit-runtime) is built from the same files as
            // libRuntimeSupport and exports every class it does, with fewer
            // in its interface: it serves a C or C++ object compiled for
            // libRuntimeSupport too, in a program that takes libRuntime for
            // its xc objects or libraries (one runtime per process, #1782).
            if (_options.runtimeMembersFile.length && ![own isEqualToString:@"RuntimeSupport"])
                [src appendFormat:@"i32 __xcc_class_abi_%u_RuntimeSupport(void) { return (i32)%u; }\n", gen, gen];
            }
        }
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    for (NSUInteger i = 0; i < libs.count; i++)
        {
        NSString* id = ids[i];
        if (!id.length)
            {
            printf("xcc: error: '%s' was built by an older xcc: its interface names no class layout, so a "
                   "program built here could call its classes through the wrong slots; rebuild it with "
                   "this xcc\n", libs[i].UTF8String);
            return nil;
            }
        if (wasm || [seen containsObject:id] || (own && [id isEqualToString:own]))
            continue;
        [seen addObject:id];
        [src appendFormat:@"i32 __xcc_class_abi_%u_%@(void);\nstatic pointer __xcc_class_abi_ref_%@ = (pointer)&__xcc_class_abi_%u_%@;\n",
                          gen, id, id, gen, id];
        }
    if (!src.length)
        return ast;
    XTLexer* lexer = [[XTLexer alloc] initWithSource:src
                                            filename:@"<class-abi>"
                                         diagnostics:_diagnostics];
    NSArray<XTToken*>* toks = [lexer tokenise];
    XTParser* parser = [[XTParser alloc] initWithTokens:toks typeTable:tt diagnostics:_diagnostics];
    parser.defaultPointerPlacement = arm64 ? XTPointerPlacementMain : XTPointerPlacementHeap;
    XTProgramNode* synth = [parser parse];
    if (!synth || _diagnostics.errorCount > 0)
        return ast;
    NSMutableArray<XTASTNode*>* decls = [ast.declarations mutableCopy];
    [decls addObjectsFromArray:synth.declarations];
    return [[XTProgramNode alloc] initWithDeclarations:decls location:ast.location];
    }

/****************************************************************************\
|* Runtime class names: the per-module half of `Object.className()` and
|* `Object.newInstanceOfClass(name)` (support/generic/lib/Object.xc).
|*
|* Generated as xc source, like the conformance helper, so it needs no IR or
|* back-end support:
|*
|*   String* _xtc_cname_<C>(void)          one per class; its address goes in
|*                                         C's itable (XTIRLowering), where
|*                                         className() finds it
|*   Object* _xtc_cnew_<hash>(String* n)   name n looked up in the module's
|*                                         class hash table (names, buckets, a
|*                                         callback per class that runs `new
|*                                         C()`); then each imported module's
|*                                         table
|*   Object* _xtc_class_new(String* n)     the root, in the module that holds
|*                                         main (or the library): calls the
|*                                         table, or returns null without one
|*   String* _xtc_class_name(Object* o)    m68k only: downcasts, most derived
|*                                         class first
|*
|* The table is emitted when this module is a library or `-c` object, imports
|* another xc module, or calls either method (`named`). A call is found by
|* sema, where it resolves to Object's method (noteClassNameUseOwner:), so the
|* first pass is built without the table and the front end starts again with
|* `named` set when sema finds one. Otherwise only the root is emitted,
|* returning null, and dead-function elimination removes it. The table's name
|* is a hash of its class names and imported tables, so two objects that emit
|* the same table merge harmlessly at link and two different ones cannot
|* collide.
|*
|* *switchable is set when a call would change what is emitted: the program
|* has the library Object, and nothing else has switched the table on.
\****************************************************************************/
- (XTProgramNode*)injectClassNames:(XTProgramNode*)ast
                        classNames:(BOOL)named
                        ifaceJsons:(NSArray<NSString*>*)ifaceJsons
                        ifacePaths:(NSArray<NSString*>*)ifacePaths
                         typeTable:(XTTypeTable*)tt
                             arm64:(BOOL)arm64
                        switchable:(nullable BOOL*)switchable
    {
    _classTableSymbol = nil;
    if (switchable)
        *switchable = NO;
    // Only where Object declares the methods: not on the 6502, and not when
    // the program runs without the library Object.
    BOOL haveObject = NO;
    BOOL definesMain = NO;
    for (XTASTNode* d in ast.declarations)
        {
        if ([d isKindOfClass:[XTClassDeclNode class]])
            {
            XTClassDeclNode* c = (XTClassDeclNode*)d;
            if (c.isExternal || c.isCategory || ![c.className isEqualToString:@"Object"])
                continue;
            for (XTMethodDeclNode* m in c.methods)
                if ([m.methodName isEqualToString:@"newInstanceOfClass"])
                    haveObject = YES;
            }
        else if ([d isKindOfClass:[XTFunctionDeclNode class]])
            {
            XTFunctionDeclNode* f = (XTFunctionDeclNode*)d;
            if (f.body && [f.funcName isEqualToString:@"main"])
                definesMain = YES;
            }
        }
    if (!haveObject)
        return ast;
    BOOL m68k = _options.m68kPlatform;
    BOOL isLib = _options.emitLib || _options.compileOnly || _options.linkJoinsXcObjects;
    BOOL emit = named || (!m68k && (isLib || ifaceJsons.count > 0));
    if (switchable)
        *switchable = !emit;
    BOOL isRoot = !_options.compileOnly || definesMain;

    // The classes this module defines, by name.
    NSMutableDictionary<NSString*, XTClassDeclNode*>* byName = [NSMutableDictionary dictionary];
    for (XTASTNode* d in ast.declarations)
        {
        if (![d isKindOfClass:[XTClassDeclNode class]])
            continue;
        XTClassDeclNode* c = (XTClassDeclNode*)d;
        // `$` cannot occur in a name anybody wrote: those are the compiler's
        // own classes (block shapes), which no one can name.
        // Nor the tensor classes (`__tensor_<T>_<R>`): values made by `new
        // tensor<T, R>(…)` alone, which every module writes for itself; nor
        // the blocks of tensor kernels (`__tkc_<hash>`).
        if (c.isExternal || c.isCategory || [c.className containsString:@"$"] || [c.className hasPrefix:@"__tensor_"] ||
            [c.className hasPrefix:@"__tkc_"])
            continue;
        byName[c.className] = c;
        }
    NSArray<NSString*>* names = [byName.allKeys sortedArrayUsingSelector:@selector(compare:)];

    NSMutableString* src = [NSMutableString string];
    NSString* table = nil;
    if (emit)
        {
        if (!m68k)
            for (NSString* n in names)
                [src appendFormat:@"String* _xtc_cname_%@(void)\n{\nreturn String.withCString(\"%@\");\n}\n", n, n];
        NSMutableArray<NSString*>* imported = [NSMutableArray array];
        for (NSString* json in ifaceJsons)
            {
            NSString* t = [XTInterfaceImporter classTableFromJSON:json];
            if (t.length && ![imported containsObject:t])
                [imported addObject:t];
            }
        // The name is a hash of the classes and imported tables, which fixes
        // the generated code, so equal tables merge at link and different
        // ones cannot collide.
        NSMutableString* key = [NSMutableString string];
        for (NSString* n in names)
            [key appendFormat:@"C %@\n", n];
        for (NSString* t in imported)
            [key appendFormat:@"I %@\n", t];
        uint32_t h = 2166136261u;
        for (const char* p = key.UTF8String; *p; p++)
            {
            h ^= (uint8_t)*p;
            h *= 16777619u;
            }
        table = [NSString stringWithFormat:@"_xtc_cnew_%u", h];
        NSUInteger n = names.count;
        NSUInteger size = 0;
        if (n)
            {
            size = 8;
            while (size < n * 2)
                size = size * 2;
            // The names as one run of bytes, each ended by a 0, and each
            // one's offset in it: integers alone, so the table is static data
            // with no relocation and no load-time constructor fills it
            // (an array of string pointers needed one in every module).
            NSMutableString* nb = [NSMutableString string];
            NSMutableString* no = [NSMutableString string];
            NSUInteger at = 0;
            for (NSUInteger i = 0; i < n; i++)
                {
                [no appendFormat:@"%@%lu", i ? @", " : @"", (unsigned long)at];
                for (const char* p = names[i].UTF8String; *p; p++)
                    {
                    [nb appendFormat:@"%@%u", at ? @", " : @"", (unsigned)(uint8_t)*p];
                    at++;
                    }
                [nb appendFormat:@"%@0", at ? @", " : @""];
                at++;
                }
            [src appendFormat:@"static u8 _xtc_cnb_%u[%lu] = { %@ };\n", h, (unsigned long)at, nb];
            [src appendFormat:@"static u32 _xtc_co_%u[%lu] = { %@ };\n", h, (unsigned long)n, no];
            NSMutableArray<NSNumber*>* buckets = [NSMutableArray array];
            for (NSUInteger i = 0; i < size; i++)
                [buckets addObject:@0];
            for (NSUInteger i = 0; i < n; i++)
                {
                const char* p = names[i].UTF8String;
                uint32_t nh = 2166136261u;
                for (; *p; p++)
                    {
                    nh ^= (uint8_t)*p;
                    nh *= 16777619u;
                    }
                NSUInteger b = nh & (size - 1);
                while (buckets[b].unsignedIntegerValue != 0)
                    b = (b + 1) & (size - 1);
                buckets[b] = @(i + 1);
                }
            NSMutableString* bl = [NSMutableString string];
            for (NSUInteger i = 0; i < size; i++)
                [bl appendFormat:@"%@%lu", i ? @", " : @"", (unsigned long)buckets[i].unsignedIntegerValue];
            [src appendFormat:@"static u32 _xtc_cb_%u[%lu] = { %@ };\n", h, (unsigned long)size, bl];
            // A new instance of class k, by its index: a function rather than
            // a table of function pointers, for the same reason. A binary
            // search of k, so a hit takes log2(n) tests, not n (a switch is a
            // chain of them). As the port's classTableMake.
            [src appendFormat:@"static Object* _xtc_cf_%u(i32 k)\n{\nif (k < (i32)0 || k >= (i32)%lu)\n    return (Object*)0;\n", h,
                              (unsigned long)n];
            XTClassTableMake(src, names, 0, n);
            [src appendString:@"}\n"];
            }
        NSMutableString* body = [NSMutableString stringWithString:@"{\n"];
        if (n)
            {
            [body appendFormat:@"i32 k = _xtc_class_at(name, _xtc_cnb_%u, _xtc_co_%u, _xtc_cb_%u, (u32)%lu);\n", h, h, h,
                               (unsigned long)(size - 1)];
            [body appendFormat:@"if (k >= (i32)0)\n    return _xtc_cf_%u(k);\n", h];
            }
        if (imported.count)
            {
            // The first library's answer is `o`'s first value: an initialiser
            // overwritten at once was a dead store, warned in every program
            // that imports libRuntime (2026-11-03). As the port.
            BOOL first = YES;
            for (NSString* t in imported)
                {
                [body appendFormat:@"%@o = %@(name);\nif (o != (Object*)0) return o;\n", first ? @"Object* " : @"", t];
                first = NO;
                }
            }
        [body appendString:@"return (Object*)0;\n}\n"];
        for (NSString* t in imported)
            [src appendFormat:@"Object* %@(String* name);\n", t];
        [src appendFormat:@"Object* %@(String* name)\n%@", table, body];
        }
    if (isRoot)
        {
        if (table)
            [src appendFormat:@"Object* _xtc_class_new(String* name)\n{\nreturn %@(name);\n}\n", table];
        else
            [src appendString:@"Object* _xtc_class_new(String* name)\n{\nreturn (Object*)0;\n}\n"];
        }
    if (m68k && isRoot)
        {
        [src appendString:@"String* _xtc_class_name(Object* o)\n{\n"];
        if (emit)
            {
            // Most derived first, so the first downcast that succeeds names the
            // receiver's own class rather than one of its ancestors.
            NSMutableDictionary<NSString*, NSNumber*>* depth = [NSMutableDictionary dictionary];
            for (NSString* n in names)
                {
                NSUInteger k = 0;
                XTClassDeclNode* c = byName[n];
                while (c && ![c.className isEqualToString:@"Object"] && k < 64)
                    {
                    k++;
                    c = byName[c.parentName ?: @"Object"];
                    }
                depth[n] = @(k);
                }
            NSArray<NSString*>* order = [names sortedArrayUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
                NSUInteger da = depth[a].unsignedIntegerValue, db = depth[b].unsignedIntegerValue;
                if (da != db)
                    return da > db ? NSOrderedAscending : NSOrderedDescending;
                return [a compare:b];
            }];
            for (NSString* n in order)
                [src appendFormat:@"if ((%@* ?)o != (%@*)0) return String.withCString(\"%@\");\n", n, n, n];
            }
        [src appendString:@"return (String*)0;\n}\n"];
        }
    if (src.length == 0)
        return ast;

    XTLexer* lexer = [[XTLexer alloc] initWithSource:src
                                            filename:@"<class-names>"
                                         diagnostics:_diagnostics];
    NSArray<XTToken*>* toks = [lexer tokenise];
    XTParser* parser = [[XTParser alloc] initWithTokens:toks typeTable:tt diagnostics:_diagnostics];
    parser.defaultPointerPlacement = arm64 ? XTPointerPlacementMain : XTPointerPlacementHeap;
    // Loops become blocks only where a block has threads to run on: the
    // arm64, x86-64, win64 and wasm32 back ends. On xt6502, the Atari and
    // arm9 a block runs serially, and the lifting only moves the loop's code.
    // Mirrored in the port (Frontend).
    parser.parAuto = _options.parAuto && [_options effectiveTarget].threads;
#ifndef __APPLE__
    // An Apple target from another host: the par runtime it would import
    // needs the SDK's frameworks (Metal, CoreFoundation), which this host has
    // not, so its loops stay loops. Mirrored in the port.
    if ([_options.effectiveTarget.os isEqualToString:@"macos"] || [_options.effectiveTarget.os isEqualToString:@"ios"])
        parser.parAuto = NO;
#endif
    parser.parDeviceDefault = _options.parDeviceDefault;
    parser.parNoFuse = _options.noParFuse;
    parser.parNoChain = _options.noParChain;
    parser.webModules = _options.useWasm32Backend;
    parser.pluginAbi = _options.pluginAbi;
    parser.goalDefault = _goalDirective ? _goalDirective : _options.goalDefault;
    parser.libraryFiles = _libraryFiles;
    XTProgramNode* synth = [parser parse];
    if (!synth || _diagnostics.errorCount > 0)
        return ast;
    // wasm32: a table imported from a library resolves in that library's
    // package, like every other function it exports.
    if (_options.useWasm32Backend)
        {
        for (NSUInteger li = 0; li < ifaceJsons.count && li < ifacePaths.count; li++)
            {
            NSString* t = [XTInterfaceImporter classTableFromJSON:ifaceJsons[li]];
            NSString* stem = ifacePaths[li].lastPathComponent;
            if (!t.length)
                continue;
            if ([stem hasPrefix:@"lib"])
                stem = [stem substringFromIndex:3];
            stem = stem.stringByDeletingPathExtension;
            for (XTASTNode* d in synth.declarations)
                if ([d isKindOfClass:[XTFunctionDeclNode class]] && !((XTFunctionDeclNode*)d).body &&
                    [((XTFunctionDeclNode*)d).funcName isEqualToString:t])
                    ((XTFunctionDeclNode*)d).importPackage = stem;
            }
        }
    _classTableSymbol = table;
    NSMutableArray<XTASTNode*>* decls = [ast.declarations mutableCopy];
    [decls addObjectsFromArray:synth.declarations];
    return [[XTProgramNode alloc] initWithDeclarations:decls location:ast.location];
    }

// NIB reflection (uxkit/026, XG-NIB §4): auto-conform designable classes to the
// binding protocol and synthesise the
// three reflection bodies. A class is "designable" if it declares any `outlet`
// field or `:action` method. The bodies are generated as xtc source, parsed with
// the real lexer/parser (sharing this compilation's type table), then transplanted
// into the real classes — far simpler than hand-building the AST, and it exercises
// the identical failable-cast / bound-method / `new` lowering the user would write.

- (XTProgramNode*)program:(XTProgramNode*)ast
    withImportedEnumConstants:(NSArray<XTDwarfInterface*>*)ifaces
    {
    if (ifaces.count == 0)
        return ast;
    NSMutableArray<XTEnumMemberNode*>* members = [NSMutableArray array];
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    // A name the source itself declares must win over an imported constant:
    // an enumerator, and a function or global too (arm9's libc has VISIT's
    // `leaf` beside a program's `u32 leaf(u32)`). As the port, which injects
    // no libc declaration the program shadows.
    for (XTASTNode* d in ast.declarations)
        {
        if ([d isKindOfClass:[XTFunctionDeclNode class]] && ((XTFunctionDeclNode*)d).funcName)
            [seen addObject:((XTFunctionDeclNode*)d).funcName];
        else if ([d isKindOfClass:[XTVariableDeclNode class]] && ((XTVariableDeclNode*)d).varName)
            [seen addObject:((XTVariableDeclNode*)d).varName];
        if (![d isKindOfClass:[XTEnumDeclNode class]])
            continue;
        for (XTEnumMemberNode* m in ((XTEnumDeclNode*)d).members)
            [seen addObject:m.memberName];
        }
    XTSourceLocation* loc = [XTSourceLocation locationWithFilename:@"<import>" line:0 column:0];
    for (XTDwarfInterface* iface in ifaces)
        {
        // Sorted so the synthesised decl is deterministic across runs.
        for (NSString* name in [iface.enumConstants.allKeys sortedArrayUsingSelector:@selector(compare:)])
            {
            if ([seen containsObject:name])
                continue;
            [seen addObject:name];
            XTEnumMemberNode* m = [[XTEnumMemberNode alloc] initWithName:name
                                                           explicitValue:iface.enumConstants[name]
                                                                location:loc];
            m.resolvedValue = iface.enumConstants[name].longLongValue;
            [members addObject:m];
            }
        }
    if (members.count == 0)
        return ast;
    XTEnumDeclNode* en = [[XTEnumDeclNode alloc] initWithName:@"$imported_constants"
                                                      members:members
                                                     location:loc];
    NSMutableArray<XTASTNode*>* decls = [ast.declarations mutableCopy];
    [decls insertObject:en atIndex:0];
    return [[XTProgramNode alloc] initWithDeclarations:decls location:ast.location];
    }

// Build body-less XTFunctionDeclNode prototypes for every typed export and
// prepend them to the program. A nil body makes each an external symbol the
// backend emits as a bare `bl <cname>` for the linker to resolve.
- (XTProgramNode*)program:(XTProgramNode*)ast
    withImportedFunctions:(NSArray<XTDwarfInterface*>*)ifaces
                usedNames:(NSSet<NSString*>*)usedNames
    {
    if (ifaces.count == 0)
        return ast;
    XTSourceLocation* loc = [XTSourceLocation locationWithFilename:@"<import>" line:0 column:0];
    NSMutableArray<XTASTNode*>* protos = [NSMutableArray array];
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    // libc is the LOWEST-precedence layer: a free function the user or an imported
    // lib already declares (e.g. Math's `random`, parsed in via `#import "Math.xc"`,
    // or Stdio's text helpers) SHADOWS the libc symbol of that name. Collect those
    // names and skip their libc protos, so the explicit import always wins.
    NSMutableSet<NSString*>* shadowed = [NSMutableSet set];
    for (XTASTNode* d in ast.declarations)
        if ([d isKindOfClass:[XTFunctionDeclNode class]])
            [shadowed addObject:((XTFunctionDeclNode*)d).funcName];
    for (XTDwarfInterface* iface in ifaces)
        {
        for (XTDwarfFunction* fn in iface.functions)
            {
            if (![usedNames containsObject:fn.name])
                continue; // not referenced — skip
            if ([shadowed containsObject:fn.name])
                continue; // shadowed by an explicit decl
            if ([seen containsObject:fn.name])
                continue; // one proto per symbol
            [seen addObject:fn.name];
            NSMutableArray<XTParamNode*>* params = [NSMutableArray array];
            for (NSUInteger i = 0; i < fn.paramTypes.count; i++)
                {
                NSString* pn = (i < fn.paramNames.count && fn.paramNames[i].length)
                                   ? fn.paramNames[i]
                                   : [NSString stringWithFormat:@"a%lu", (unsigned long)i];
                [params addObject:[[XTParamNode alloc] initWithType:fn.paramTypes[i]
                                                               name:pn
                                                           location:loc]];
                }
            XTFunctionDeclNode* proto =
                [[XTFunctionDeclNode alloc] initWithName:fn.name
                                             returnTypes:@[ fn.returnType ]
                                              parameters:params
                                               isVarArgs:fn.isVarArgs
                                                    body:nil
                                                location:loc];
            proto.mangledName = fn.name; // bare C symbol — no overload mangling
            proto.isCImport = YES;       // C/AAPCS ABI (esp. variadic arg passing)
            [protos addObject:proto];
            }
        }
    if (protos.count == 0)
        return ast;
    [protos addObjectsFromArray:ast.declarations];
    return [[XTProgramNode alloc] initWithDeclarations:protos location:ast.location];
    }

// Predefine the layout-driven printf buffer macros, the bank(...) builtin
// selector constants, the ARCH_<arch> sentinel, the heap pointer width,
// and the user's -D defines. Mirrors the corpus-harness frontend setup so
// the same library source files (Stdio, Foundation, …) resolve cleanly.
- (void)setupPreprocessor:(XTPreprocessor*)pp arm64:(BOOL)arm64
    {
    XTMemoryModel* m = _options.memoryModel;
    NSArray* fmtR = m.buffers[@"stdio_fmt"];
    NSUInteger fmtB = (fmtR.count == 2) ? [fmtR[0] unsignedIntegerValue] : 0;
    NSArray* pfR = m.buffers[@"printf"];
    NSUInteger pfB = (pfR.count == 2) ? [pfR[0] unsignedIntegerValue] : 0;
    [pp defineMacro:@"XT_STDIO_FMT_BUF"
              value:[NSString stringWithFormat:@"$%04lX", (unsigned long)fmtB]];
    [pp defineMacro:@"XT_PRINTF_BUF"
              value:[NSString stringWithFormat:@"$%04lX", (unsigned long)pfB]];
    [pp defineMacro:@"XT_PRINTF_DATA_BUF"
              value:[NSString stringWithFormat:@"$%04lX", (unsigned long)(pfB + 2)]];

    [pp defineMacro:@"BANK_DATA" value:@"0"];
    [pp defineMacro:@"BANK_CODE" value:@"1"];
    [pp defineMacro:@"BANK_C" value:@"2"];

    // The target table's library defines: ARCH_<cpu>, OS_<os> (with OS_darwin
    // and OS_unix where they hold), LIBC_<libc> and ENV_simulator. A front end
    // run on its own (the diff harnesses) finds its row from its flags, as the
    // port's does.
    for (NSString* m in _options.effectiveTarget.macros)
        [pp defineMacro:m value:@"1"];

    [pp defineMacro:@"XTC_POINTER_WIDTH" value:@"4"];
    // Checked.xc's interior-pointer lookup is the debug build's alone: under
    // =light its checks inline into loops, which must hold no call.
    // The Atari ST has no array-block table and no stack to report, so its
    // -fbounds-check makes the short checks, as =light does (#596).
    BOOL st68k = [_options.effectiveTarget.codegen isEqualToString:@"68k"];
    [pp defineMacro:@"XT_CHECK_FULL" value:(_options.boundsCheck && _options.boundsReport && !st68k) ? @"1" : @"0"];

    // Target-shape macros mirrored from the legacy driver. Inline asm
    // in the runtime library / library classes references these because
    // the preprocessor can't #ifdef on a memory-model property.
    //
    // The xtc *software* stack (XTC_SP) only exists on flat/standard
    // targets whose 256-byte hardware stack is too shallow for the
    // runtime libs' recursion frames. xt has a 4 KB hidden hardware
    // stack, so it drops XTC_SP entirely and the libs push those frames
    // on the hardware stack instead (gated by XTC_LIB_HWSTACK below) —
    // leaving the backend's spill-frame SSP as the one and only software
    // stack pointer. Defining XTC_SP on xt at all is therefore wrong: it
    // used to alias the backend's SSP at $8A.
    if (m.kind != XTMemoryModelKindXT)
        {
        [pp defineMacro:@"XTC_SP_LO" value:@"$82"];
        [pp defineMacro:@"XTC_SP_HI" value:@"$83"];
        }
    [pp defineMacro:@"XTC_HP_LO"
              value:[NSString stringWithFormat:@"$%02X", m.zpHPStart]];
    [pp defineMacro:@"XTC_HP_HI"
              value:[NSString stringWithFormat:@"$%02X", m.zpHPStart + 1]];
    if (m.isBanked)
        [pp defineMacro:@"XTC_TARGET_BANKED" value:@"1"];
    else
        [pp defineMacro:@"XTC_TARGET_STANDARD" value:@"1"];
    [pp defineMacro:@"XTC_TARGET_SHADOW" value:m.hasShadow ? @"1" : @"0"];
    [pp defineMacro:@"XTC_HAS_CLOAKED" value:(m.portBMask != 0) ? @"1" : @"0"];
    // Route the runtime libs' recursion frames onto the CPU hardware
    // stack when the target has a deep enough one: cloak-capable targets
    // (PORTB unmaps the software-stack window mid-cloak) or xt (4 KB
    // hidden stack). Flat xl stays on the software stack (XTC_SP).
    [pp defineMacro:@"XTC_LIB_HWSTACK"
              value:(m.portBMask != 0 || m.kind == XTMemoryModelKindXT) ? @"1" : @"0"];

    [_options.defines enumerateKeysAndObjectsUsingBlock:
                          ^(NSString* k, NSString* v, BOOL* stop) {
                            [pp defineMacro:k value:v];
                          }];
    // Which libRuntime the image shares, by the state it carries (#1696). As
    // the port.
    if (_options.runtimeLibFile.length && XTSharesStdState(_options.effectiveTarget))
        {
        NSString* json = [XTInterfaceImporter interfaceJSONFromLibrary:_options.runtimeLibFile];
        NSDictionary* root = json.length ? [XTInterfaceImporter rootFromJSON:json] : nil;
        NSString* st = [root isKindOfClass:[NSDictionary class]] ? root[@"stdState"] : nil;
        // …with the hash of its files for plugin hosts and their plugins after
        // a `+` (#1853). As the port's IfaceImport.runtimeStateOf.
        NSString* pst = [root isKindOfClass:[NSDictionary class]] ? root[@"pluginSharedState"] : nil;
        if ([st isKindOfClass:[NSString class]] && st.length && [pst isKindOfClass:[NSString class]] && pst.length)
            st = [NSString stringWithFormat:@"%@+%@", st, pst];
        if ([st isKindOfClass:[NSString class]] && st.length)
            [pp defineMacro:@"XC_RUNTIME_STATE" value:[NSString stringWithFormat:@"\"%@\"", st]];
        }
    }

// Run preprocess → lex → parse → sema → IR-lower → verify, returning the
// verified IR module on success or nil on any frontend error. Both
// compileFile: (in-process backend) and xtc-fe (writes IR text and exits)
// call this — the split keeps the frontend in one canonical place.
/****************************************************************************\
|* The tensor class names (`__tensor_<T>_<R>`) a text holds: an imported
|* interface's, in order of first appearance. Mirrored in the port.
\****************************************************************************/
+ (NSArray<NSString*>*)tensorNamesInText:(NSString*)text
    {
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    NSUInteger n = text.length;
    NSRange r = [text rangeOfString:@"__tensor_"];
    while (r.location != NSNotFound)
        {
        NSUInteger e = r.location + r.length;
        while (e < n)
            {
            unichar c = [text characterAtIndex:e];
            if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'))
                break;
            e++;
            }
        // A whole name only: not a run inside a longer one, such as an
        // overload's symbol (`OvLib$n__C__tensor_f16_2_C__tensor_i32_1`), whose
        // tail read as a class whose element type was `f16:pack(2, C)`
        // (#1702). Its parameters' types are in the text on their own. As the
        // port.
        unichar before = r.location > 0 ? [text characterAtIndex:r.location - 1] : ' ';
        BOOL whole = !((before >= 'a' && before <= 'z') || (before >= 'A' && before <= 'Z')
                       || (before >= '0' && before <= '9') || before == '_');
        NSString* nm = [text substringWithRange:NSMakeRange(r.location, e - r.location)];
        if (whole && [XTParser tensorClassSource:nm] && ![out containsObject:nm])
            [out addObject:nm];
        r = [text rangeOfString:@"__tensor_" options:0 range:NSMakeRange(e, n - e)];
        }
    return out;
    }

/****************************************************************************\
|* The kernels a pass has, joined with those its sema asks for, sorted; nil
|* when it asks for none it lacks. Mirrored in the port.
\****************************************************************************/
+ (nullable NSArray<NSString*>*)tensorKernels:(nullable NSArray<NSString*>*)have with:(NSArray<NSString*>*)want
    {
    NSMutableSet<NSString*>* all = [NSMutableSet setWithArray:have ?: @[]];
    BOOL more = NO;
    for (NSString* k in want)
        if (![all containsObject:k])
            {
            [all addObject:k];
            more = YES;
            }
    return more ? [all.allObjects sortedArrayUsingSelector:@selector(compare:)] : nil;
    }

- (nullable XTIRModule*)compileFrontendForFile:(NSString*)inputFile
    {
    _classNamesUsed = NO;
    _atFmtUsed = NO;
    _packRoutines = 0;
    _tensorImport = NO;
    _secretImport = NO;
    _classArenaImport = NO;
    _tensorKernels = nil;
    _tensorRegions = nil;
    _parMatmul = NO;
    return [self frontendPassForFile:inputFile];
    }

// One pass of the front end. It starts again from the top, with an option
// turned on, when the program turns out to need what that option adds: the
// par runtime (after the parse), and the class-name table and Stdio's `%@`
// support (after sema). The first pass's diagnostics are dropped by the
// restart. As the port's lowerUnit.
- (nullable XTIRModule*)frontendPassForFile:(NSString*)inputFile
    {
    BOOL arm64 = _options.useArm64Backend;

    NSString* rawSource = [NSString stringWithContentsOfFile:inputFile
                                                    encoding:NSUTF8StringEncoding
                                                       error:nil];
    if (!rawSource)
        {
        fprintf(stderr, "xcc: error: cannot read '%s'\n", inputFile.UTF8String);
        return nil;
        }
    [_diagnostics registerSource:rawSource forFile:inputFile];
    // Where this unit's diagnostics start: a --par-style=auto restart drops the first
    // pass's.
    NSUInteger diagMark = _diagnostics.diagnostics.count;

    NSArray<NSString*>* includePaths = [self resolveIncludePaths];

    // ── Preprocess ───────────────────────────────────────────────────────
    XTPreprocessor* pp = [[XTPreprocessor alloc] initWithDiagnostics:_diagnostics];
    pp.includePaths = includePaths;
    pp.libraryPaths = [self resolveLibraryPaths];
    // The standard library is the include dirs the DRIVER appended after the
    // user's -I ones, the `lib` trees (not the win64 selfhost-iface stubs).
    // A file imported from one of them is ambient for the interface (bug 637).
        {
        NSMutableArray<NSString*>* std = [NSMutableArray array];
        for (NSUInteger i = _options.includePaths.count; i < includePaths.count; i++)
            if ([includePaths[i].lastPathComponent isEqualToString:@"lib"])
                {
                // Absolute, as the preprocessor's file keys are: `-H .`
                // gives a relative support root.
                NSString* dir = includePaths[i];
                if (!dir.isAbsolutePath)
                    dir = [[[NSFileManager defaultManager] currentDirectoryPath]
                        stringByAppendingPathComponent:dir];
                [std addObject:[dir stringByStandardizingPath]];
                }
        // The Crypto framework's files the standard library compiles in come
        // first among its dirs: a name in them is the file itself, and the
        // same name in generic/lib only the error a program's own import
        // meets.
        if (_cryptoLibDir)
            {
            NSString* dir = _cryptoLibDir;
            if (!dir.isAbsolutePath)
                dir = [[[NSFileManager defaultManager] currentDirectoryPath]
                    stringByAppendingPathComponent:dir];
            [std insertObject:[dir stringByStandardizingPath] atIndex:0];
            pp.stdlibOnlyPaths = @[ _cryptoLibDir ];
            }
        pp.stdlibDirs = std;
        }
    // Shared-lib resolution order by target object format: arm64 macOS is Mach-O
    // (`.dylib`); win64 is PE (`.dll`, with a `.dll.a` import lib beside it); every
    // other shared-lib target (x86-64 / arm9) is ELF (`.so`). Pin the right one
    // first so a stale sibling of the wrong format in a -L dir never gets picked.
    // For win64 the `.dll` is preferred (it carries the `.xtc_iface` section the
    // front end reads); the linker derives the `.dll.a` import lib from it.
    // The row's order (the target table): win64's DLL, its import lib or a
    // system import lib (libuser32.a); wasm32's lib<X>.wasm; macOS and iOS
    // .dylib first; android and arm64 Linux .so alone; the rest .so first.
    pp.sharedLibExtensions = _options.effectiveTarget.libExts;
    // Third-party tree: /opt/xcc/3p — a SIBLING of the versioned install
    // root, so it survives make install's prune and compiler upgrades.
    // XCC_3P overrides (tests, unusual layouts). Probed between the explicit
    // -L dirs and the appended defaults; see the header note on
    // explicitLibraryPathCount and private:docs/Design/third-party-libraries.md.
    pp.thirdPartyRoots = [self resolveThirdPartyRoots];
    pp.targetArchName = _options.useWin64Backend    ? @"win64"
                        : _options.useX86_64Backend ? @"x86_64"
                        : _options.useWasm32Backend ? @"wasm32"
                        : _options.useArm9Backend   ? @"arm9"
                        : _options.useArm64Backend  ? @"arm64"
                        : _options.m68kPlatform     ? @"atarist"
                                                    : (_options.memoryModel.platform ?: nil);
    // The row's platform layer (the target table): ios, ios-sim, android.
    pp.targetPlatformName = _options.effectiveTarget.platformLayer;
    pp.ifaceNeedsV2 = [_options effectiveTarget].compactObjects;
    pp.explicitLibraryPathCount = _options.explicitLibraryPathCount;
    // macOS and iOS: `#import <F>` may name a system framework.
    // On exactly when the row names an Apple SDK (the target table): android
    // and arm64 Linux are the arm64 back end with no frameworks to import.
    NSString* sdkName = _options.effectiveTarget.appleSdk;
    if (sdkName)
        {
        pp.appleFrameworks = YES;
        NSMutableArray<NSString*>* sdks = [NSMutableArray array];
        const char* sdkroot = getenv("SDKROOT");
        if (sdkroot && *sdkroot)
            [sdks addObject:@(sdkroot)];
        NSString* plat = [sdkName isEqualToString:@"iphoneos"] ? @"ios"
                       : [sdkName isEqualToString:@"iphonesimulator"] ? @"ios-sim" : nil;
        if ([plat isEqualToString:@"ios"])
            [sdks addObject:@"/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"];
        else if ([plat isEqualToString:@"ios-sim"])
            [sdks addObject:@"/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"];
        else
            [sdks addObjectsFromArray:@[ @"/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk",
                                         @"/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk" ]];
        for (NSString* sdk in sdks)
            {
            BOOL isDir = NO;
            if ([[NSFileManager defaultManager] fileExistsAtPath:[sdk stringByAppendingPathComponent:@"usr/lib"]
                                                     isDirectory:&isDir] && isDir)
                {
                pp.appleSdkRoot = sdk;
                break;
                }
            }
        }
    // Auto-include the platform's system-dependent header so source stays
    // platform-agnostic: Platform.xc resolves from support/<platform>/lib first
    // (the win64 one does `#import <user32>` …), then the empty generic fallback.
    if ([self resolvePlatformPrelude])
        pp.platformPrelude = @"Platform.xc";
    if (_parAutoImport)
        pp.autoImport = @"Par.xc";
    // Tensor types are views of a TensorStorage: imported once the parse
    // finds one (see after the parse).
    if (_tensorImport)
        pp.autoImport = pp.autoImport.length ? [pp.autoImport stringByAppendingString:@";TensorStorage.xc"] : @"TensorStorage.xc";
    // A secret's wipes call Memory.wipe (#1605): imported once the parse finds
    // one (see after the parse). As the port.
    if (_secretImport)
        pp.autoImport = pp.autoImport.length ? [pp.autoImport stringByAppendingString:@";Memory.xc;Data.xc"] : @"Memory.xc;Data.xc";
    // The kernels of tensor expressions run on TensorPar.xc (and Par.xc).
    if (_tensorKernels.count)
        pp.autoImport = [pp.autoImport stringByAppendingString:@";TensorPar.xc"];
    if (_packRoutines)
        pp.tailImport = [XTPreprocessor packTailImport:_packRoutines];
    // The class-array arena of the rows whose retain and release are runtime
    // calls (#636). As the port.
    if (_classArenaImport)
        pp.autoImport = pp.autoImport.length ? [pp.autoImport stringByAppendingString:@";ClassArena.xc"] : @"ClassArena.xc";
    // Checked subscripts take their checks from Checked.xc: everywhere under
    // -fbounds-check=light, and under -fbounds-check wherever the row has no
    // checked runtime (macOS and iOS link rt-checked's backtracing reporter).
    if (_options.boundsCheck && (!_options.boundsReport || _options.effectiveTarget.checkedRuntime.length == 0))
        pp.autoImport = pp.autoImport.length ? [pp.autoImport stringByAppendingString:@";Checked.xc"] : @"Checked.xc";
    // The vtable check (#34), in both modes, on the 64-bit rows (the compact
    // objects ones), whose images describe their class tables' range.
    if (_options.boundsCheck && _options.effectiveTarget.compactObjects)
        pp.autoImport = pp.autoImport.length ? [pp.autoImport stringByAppendingString:@";CheckedVtbl.xc"] : @"CheckedVtbl.xc";
    // libRuntime (owner, 2026-11-03), as the port's buildPP: building it, its
    // files are the module's own; a program is offered the target's prebuilt
    // one, imported at the first file of it the unit imports.
    if (_options.runtimeMembersFile.length)
        {
        NSString* list = [NSString stringWithContentsOfFile:_options.runtimeMembersFile
                                                   encoding:NSUTF8StringEncoding
                                                      error:NULL];
        NSMutableSet<NSString*>* names = [NSMutableSet set];
        for (NSString* raw in [list componentsSeparatedByString:@"\n"])
            {
            NSString* l = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (l.length && ![l hasPrefix:@"#"])
                [names addObject:l];
            }
        pp.runtimeMembers = names;
        // …and, on a target whose plugin hosts and plugins share state, the
        // files it carries for them alone (#1853). As the port.
        if (_options.runtimeSharedFile.length && XTSharesStdState(_options.effectiveTarget))
            {
            NSString* sl = [NSString stringWithContentsOfFile:_options.runtimeSharedFile
                                                     encoding:NSUTF8StringEncoding
                                                        error:NULL];
            NSMutableArray<NSString*>* shared = [NSMutableArray array];
            for (NSString* raw in [sl componentsSeparatedByString:@"\n"])
                {
                NSString* l = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if (l.length && ![l hasPrefix:@"#"])
                    [shared addObject:l];
                }
            if (shared.count)
                pp.sharedTail = shared;
            }
        }
    else if (_options.runtimeLibFile.length)
        {
        pp.libraryPaths = [pp.libraryPaths arrayByAddingObject:_options.runtimeLibFile.stringByDeletingLastPathComponent];
        NSArray* offer = [pp providesOfLibrary:_options.runtimeLibFile] ?: @[];
        // A program that loads plugins takes libRuntime as an import at its
        // Plugin.xc, on the targets that share state (#1696). As the port.
        if (!_options.emitLib && XTSharesStdState(_options.effectiveTarget))
            offer = [offer arrayByAddingObject:@"Plugin.xc"];
        pp.runtimeOffer = [NSSet setWithArray:offer];
        }
    // An xc library provides the standard-library files it carries beyond
    // those it takes from libRuntime or another library, as libRuntime its
    // members: a client then compiles no copy of their code or state (#1695).
    // As the port's buildPP.
    if (_options.emitLib && !_options.runtimeMembersFile.length)
        pp.runtimeAllStd = YES;
    [self setupPreprocessor:pp arm64:arm64];
    // The `%@` gate: every backend's Stdio pulls in the Object root (and
    // String) for `%@` -> description() dispatch only when the program passes
    // a format that holds one, in its own code or an imported file's. Sema
    // finds that (usesAtFormat), so the first pass is built without it and
    // the restart after sema turns it on. It fences off a heavy dependency on
    // the small targets, not just a code branch.
    [pp defineMacro:@"HAS_ATFMT" value:_atFmtUsed ? @"1" : @"0"];
    // The GPU runtimes' tiled matrix kernel (ParGemmGpu.xc) is compiled in
    // only for a unit with a grid block that may be a matrix product (the
    // restart after the parse), and always into libRuntime. Mirrored in the
    // port.
    [pp defineMacro:@"PAR_MATMUL" value:(_parMatmul || _options.runtimeMembersFile.length) ? @"1" : @"0"];

    [pp preProvide:_preProvided];
    [pp setTakenStd:_takenStd ?: @{}];
    [pp preCarry:_preCarried];
    NSString* expanded = nil;
    expanded = [pp preprocessSource:rawSource filename:inputFile];
    // A library the unit named provides standard-library files the unit had
    // read as source before it: again, with them skipped from the first, so the
    // unit has the library's copy alone (#1695). As the port.
    // …and a library being built had taken as its own a file a library it
    // names later carries as source: again, leaving it source from the first.
    if (expanded && !_diagnostics.hasFatalError && (pp.lateProvided.count || pp.lateCarried.count))
        {
        if (!_preProvided)
            _preProvided = [NSMutableArray array];
        if (!_preCarried)
            _preCarried = [NSMutableArray array];
        [_preProvided addObjectsFromArray:pp.lateProvided];
        [_preCarried addObjectsFromArray:pp.lateCarried];
        [_diagnostics truncateToCount:diagMark];
        return [self frontendPassForFile:inputFile];
        }
    // A program that can load xc code at run time shares the runtime with it:
    // one that imports Plugin, as one that imports an xc library (below).
    // Only win64 has it pending; elsewhere a program takes it already. As the
    // port.
    if (expanded && !_diagnostics.hasFatalError && _options.pendingRuntimeLibFile.length
        && !_options.runtimeLibFile.length && [pp.stdlibFiles.allValues containsObject:@"Plugin.xc"])
        {
        [_options takePendingRuntime];
        _tookPendingRuntime = YES;
        [_diagnostics truncateToCount:diagMark];
        return [self frontendPassForFile:inputFile];
        }
    _goalDirective = pp.goalDirective;
    _libraryFiles = pp.libraryFiles;
    _preludeFiles = pp.preludeFiles;
    _stdlibFiles = pp.stdlibFiles;
    _stdlibDirs = pp.stdlibDirs;
    _ownDefines = pp.ownDefines;
    _definesWithFiles = pp.definesWithFiles;
    _providedFiles = pp.providedFiles;
    _runtimeFileNames = [pp.runtimeFileNames copy];
    _sharedStdlibFiles = [pp.sharedStdlibFiles copy] ?: @{};
    // A plugin host or a library, on a target that shares state, sees and
    // binds the files libRuntime carries for plugin hosts and their plugins
    // (#1853, #1908). As the port's pluginUnit (a plugin's build is the
    // port's alone).
    // …a library only when it compiles one of the files its libRuntime carries
    // for plugin hosts and their plugins (libUXKit's RunLoop.xc). As the
    // port's compilesPluginShared.
    BOOL compilesShared = NO;
    if (_options.emitLib && _options.runtimeLibFile.length)
        {
        NSString* rj = [XTInterfaceImporter interfaceJSONFromLibrary:_options.runtimeLibFile];
        NSDictionary* rr = rj.length ? [NSJSONSerialization JSONObjectWithData:[rj dataUsingEncoding:NSUTF8StringEncoding]
                                                                      options:0 error:NULL] : nil;
        NSArray* ps = [rr isKindOfClass:[NSDictionary class]] && [rr[@"pluginShared"] isKindOfClass:[NSArray class]]
                      ? rr[@"pluginShared"] : @[];
        NSMutableSet* mine = [NSMutableSet setWithArray:_stdlibFiles.allValues];
        [mine addObjectsFromArray:_runtimeFileNames.allValues];
        for (NSString* n in ps)
            if ([mine containsObject:n])
                compilesShared = YES;
        }
    _pluginUnit = XTSharesStdState(_options.effectiveTarget) && !_options.runtimeMembersFile.length
                  && (compilesShared || [_stdlibFiles.allValues containsObject:@"Plugin.xc"]
                      || [pp.requestedProvided containsObject:@"Plugin.xc"]);
    [XTInterfaceImporter setPluginUnit:_pluginUnit];
    // The provided standard-library files this unit imports: a library's
    // interface shows their declarations alone of those files' (#1674).
    [XTInterfaceImporter setRequestedStdFiles:pp.requestedProvided];
    if (!expanded || _diagnostics.hasFatalError)
        {
        [_diagnostics printAll];
        // Only when nothing said why: an error reported is the whole story,
        // as the port tells it.
        if (_diagnostics.errorCount == 0)
            fprintf(stderr, "xcc: preprocess failed\n");
        return nil;
        }
    if (_options.preprocessedOutputPath)
        {
        NSError* err = nil;
        [expanded writeToFile:_options.preprocessedOutputPath
                   atomically:YES
                     encoding:NSUTF8StringEncoding
                        error:&err];
        if (err)
            {
            fprintf(stderr, "xcc: error: cannot write -E output to '%s'\n",
                    _options.preprocessedOutputPath.UTF8String);
            return nil;
            }
        }

    // ── Lex ──────────────────────────────────────────────────────────────
    XTLexer* lexer = [[XTLexer alloc] initWithSource:expanded
                                            filename:inputFile.lastPathComponent
                                         diagnostics:_diagnostics];
    NSArray<XTToken*>* tokens = nil;
    tokens = [lexer tokenise];
    if (_diagnostics.hasFatalError)
        {
        [_diagnostics printAll];
        return nil;
        }

    // ── Library metadata imports (#import <lib> that resolved to a .so) ──
    // The widths go up FIRST, because the DWARF reader RECOMPUTES an imported
    // struct's field offsets at the front end's current pointer width: reading
    // the metadata before this line laid `struct __sFILE` out with 2-byte
    // pointers on arm9, so every field past the first pointer sat at the wrong
    // offset while the struct kept its true C size.
    // Pointer width for the AST and the IR layout: the target's NATIVE width,
    // so it agrees with what the backend actually lays out and loads. It must,
    // because `sizeof` reports it and struct offsets are built from it — arm64
    // used to say 2 here while its backend used 8, so `sizeof(u8@)` was 2 and a
    // struct with a pointer member got a 2-byte slot that the 64-bit store then
    // overran. The banked 6502 keeps 3 ([addr-lo, addr-hi, bank]).
    // NB: the front end is spawned with `-m <platform>`, not `-A <arch>`, so key
    // off the platform flag as well — `-m atarist` sets m68kPlatform, not
    // useM68kBackend, and m68k would otherwise fall through to the 6502's 3.
    // The widths and caps below are the target row's layout columns.
    XTTarget* layoutRow = [_options effectiveTarget];
    [XTPointerType setHeapPointerWidth:layoutRow.pointerWidth];
    // …and the width of the allocation header's COUNT field, which is a
    // different number: arm9 and m68k share a 4-byte pointer but hold 4- and
    // 2-byte counts. `.length` is typed from this, so a wrong value here
    // truncates every long array rather than mis-sizing anything (bug 234).
    // Per RUNTIME HEADER, and they differ: arm64's is 38 bytes with a u64
    // count at payload-26; x86-64/win64's is 30 bytes with a u32 at
    // payload-22; arm9's 24 with a u32; m68k's 10 with a u16. Reading the
    // pointer width instead would have claimed 8 for x86-64 and invented
    // 32 bits the header does not have.
    // Capped at 4 even where the header holds 8 (arm64): 4G elements is beyond
    // any real use, and it keeps `.length` the SAME type on every 32/64-bit
    // target, so portable source sees one width and the for-in / slice index
    // arithmetic never has to carry a u64.
    // m68k: [count:2][elemSize:2]; xt6502 stores none.
    [XTPointerType setHeapCountWidth:layoutRow.countWidth];
    // Struct FIELD alignment cap (blewit #5): fields align to
    // min(natural alignment, cap), and the offsets land in the IR layout,
    // which every backend reads verbatim. 8 = full C natural alignment on
    // the register targets; 2 = the m68k C ABI (and keeps multi-byte fields
    // off odd addresses, where a 68000 takes an address error); 1 = the
    // xt6502's tightly packed layout, unchanged. `:packed` structs ignore
    // the cap entirely.
    // The tail cap (what sizeof rounds up to) is 2 on m68k and 8 elsewhere,
    // xt6502 included.
    [XTStructType setFieldAlignmentCap:layoutRow.fieldAlign tailCap:layoutRow.tailAlign];
    // `float` is 4-byte IEEE single on every target. Native backends have a
    // hardware FPU; xt6502 reaches IEEE through the MECH math coprocessor
    // (private:docs/Design/mech-offload-xt6502.md), so the bespoke 5-byte softfloat is
    // retired. The layout must match the backend or the opt passes fold struct
    // offsets the backend then disagrees with (the type-width invariant).
    BOOL ieeeFloat = YES;
    [XTType setFloatWidth:ieeeFloat ? 4 : 5];
    [XTType setFloatIsIEEE:ieeeFloat];

    // Read each library's self-description (.dynsym ∩ DWARF) and bring its
    // types + function prototypes into scope, so the user's source type-
    // checks against the actual library binary. See library-imports.md.
    // Split metadata imports: an xtc library carries a `.xtc.iface` section
    // (binary xtc module, B1); a C library carries only DWARF. xtc libs are
    // reconstructed from their interface; C libs go through the DWARF reader.
    NSMutableArray<NSString*>* cLibPaths = [NSMutableArray array];
    NSMutableArray<NSString*>* xtcLibPaths = [NSMutableArray array];
    NSMutableArray<NSString*>* xtcLibJsons = [NSMutableArray array];
    NSMutableArray<NSString*>* cImportNames = [NSMutableArray array]; // for --emit-lib
    // C libraries the user #imported EXPLICITLY (e.g. a Win32 system import lib
    // like libuser32.a). They have no introspectable interface, so the
    // --as-needed "referenced?" test below can't see their symbols — link them
    // unconditionally, because the user asked for them by name.
    NSMutableArray<NSString*>* explicitCLibs = [NSMutableArray array];
    // The win64 system import libs (mingw sysroot: libuser32.a, …) come in via the
    // ambient Platform.xc, so they are AMBIENT — every win64 program already has
    // them. A --emit-lib DLL must NOT record them as C-library dependencies its
    // clients must re-resolve (the client's own Platform.xc provides them).
    NSString* win64SysLibDir = nil;
    if (_options.useWin64Backend)
        {
        const char* tc = getenv("XTC_WIN64_TOOLCHAIN");
        win64SysLibDir = [(tc ? @(tc) : @"/opt/clang/win64")
            stringByAppendingPathComponent:@"x86_64-w64-mingw32/lib"];
        }
    // Which of the libraries the program's own files import (#786): one only
    // the standard library imports (a system library its runtime calls) does
    // not make the program's arrays the system's. As the port.
    {
    NSString* root = [self resolveSupportRoot];
    NSString* rootSlash = root.length ? ([[root stringByStandardizingPath] hasSuffix:@"/"] ? [root stringByStandardizingPath]
                                                                                             : [[root stringByStandardizingPath] stringByAppendingString:@"/"])
                                      : nil;
    NSMutableSet<NSString*>* own = [NSMutableSet set];
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    for (NSString* p in [self importsWithStateOwners:pp.metadataImports])
        {
        [seen addObject:p];
        NSArray<NSString*>* by = [pp importersOf:p];
        BOOL mine = by == nil;
        for (NSString* f in by)
            {
            NSString* a = [f isAbsolutePath] ? [f stringByStandardizingPath]
                                              : [[[[NSFileManager defaultManager] currentDirectoryPath]
                                                    stringByAppendingPathComponent:f] stringByStandardizingPath];
            BOOL lib = [a containsString:@"/support/"] || (rootSlash && ([a hasPrefix:rootSlash] || [a containsString:rootSlash]));
            if (!lib)
                mine = YES;
            }
        if (mine)
            [own addObject:p];
        }
    _ownLibs = own;
    _seenLibs = seen;
    }
    NSMutableArray<NSString*>* frameworkImports = [NSMutableArray array];
    for (NSString* p in [self importsWithStateOwners:pp.metadataImports])
        {
        // A system framework: linked as -framework, declaring nothing. It
        // travels to the link in the needs list, still marked.
        if ([p hasPrefix:@"framework:"])
            {
            [frameworkImports addObject:p];
            continue;
            }
        NSString* json = [XTInterfaceImporter interfaceJSONFromLibrary:p];
        // Interface format-version gate: one 3p tree serves every installed
        // compiler, so an interface serialised by a NEWER xcc is refused with
        // a diagnosis instead of misparsing. Absent field = pre-versioning
        // library, read as v1.
        if (json.length)
            {
            NSDictionary* hdr = [XTInterfaceImporter rootFromJSON:json];
            NSInteger v = [hdr[@"ifaceVersion"] integerValue]; // absent -> 0
            // v2 since the compact object header (a fourth vtable header
            // word, an 8-byte instance header), v3 since an xc variadic takes
            // its tail through a pointer to its caller's pack area (#1315), on
            // every target. A library built by an earlier xcc would pass or
            // read its variadic arguments the old way, so it is refused; a
            // newer format is refused too. As the port.
            if (v != 3)
                {
                NSString* why = v > 3
                    ? [NSString stringWithFormat:@"'%@' carries interface format v%ld, serialised by a newer "
                                                 @"xcc than this one (reads v3) — upgrade the compiler or "
                                                 @"rebuild the library with this one",
                                                 p, (long)v]
                    : [NSString stringWithFormat:@"'%@' carries interface format v%ld, from an xcc that "
                                                 @"passed variadic arguments the old way (this one reads v3) — "
                                                 @"rebuild the library with this compiler",
                                                 p, (long)(v < 1 ? 1 : v)];
                [_diagnostics emitError:why
                                     at:[XTSourceLocation locationWithFilename:@"<import>" line:0 column:0]];
                continue;
                }
            // A v3 interface from an xcc that did not record `throws` (#1438):
            // its throwing functions would be called as plain ones.
            if (![hdr[@"throwsKnown"] boolValue])
                {
                NSString* why = [NSString stringWithFormat:@"'%@' carries an interface from an xcc that did not "
                                                           @"record which functions throw (#1438) — rebuild the "
                                                           @"library with this compiler", p];
                [_diagnostics emitError:why
                                     at:[XTSourceLocation locationWithFilename:@"<import>" line:0 column:0]];
                continue;
                }
            }
        // win64: an xc library, so the program shares its runtime: take the
        // pending libRuntime and start again, as libRuntime is read before
        // every import. As the port.
        if (json.length && _options.pendingRuntimeLibFile.length && !_options.runtimeLibFile.length
            && ![p hasSuffix:@".xtc.iface"] && ![p.lastPathComponent hasPrefix:@"libRuntime"])
            {
            [_options takePendingRuntime];
            _tookPendingRuntime = YES;
            [_diagnostics truncateToCount:diagMark];
            return [self frontendPassForFile:inputFile];
            }
        if (json.length)
            {
            [xtcLibPaths addObject:p];
            [xtcLibJsons addObject:json];
            }
        else
            {
            [cLibPaths addObject:p];
            [explicitCLibs addObject:p];
            BOOL ambient = win64SysLibDir &&
                           [[p stringByStandardizingPath] hasPrefix:[win64SysLibDir stringByStandardizingPath]];
            if (!ambient)
                [cImportNames addObject:cLibraryNameFromPath(p)];
            }
        }
    // An imported xtc library tells us which C libraries ITS types come from, and we
    // re-import the same .so through the same DWARF reader. A REFERENCE, not a copy:
    // a binding library exposes a C library's types (Xtg: "a view IS a GEM object",
    // so objects() returns OBJECT@), and those types are not the binding library's to
    // describe. Re-serialising OBJECT would let two libraries silently disagree about
    // its layout after an aes.h change — and a layout disagreement across a .so is the
    // worst failure this project has: nothing type-checks it, nothing reports it.
    for (NSString* json in xtcLibJsons)
        {
        for (NSString* nm in [XTInterfaceImporter cImportsFromJSON:json])
            {
            NSString* path = [self resolveCLibraryNamed:nm];
            if (!path)
                {
                [_diagnostics emitError:[NSString stringWithFormat:
                                                      @"imported library needs C library '%@' for its types, but "
                                                      @"lib%@.so is not on the library search path — add -L",
                                                      nm, nm]
                                     at:[XTSourceLocation locationWithFilename:@"<import>" line:0 column:0]];
                continue;
                }
            if (![cLibPaths containsObject:path])
                [cLibPaths addObject:path];
            }
        }
    // Native-by-default: a target with a real libc (the arm9 loader) ALWAYS has it
    // available — auto-import libc so source needs no `#import <c>` and stays
    // portable. It enters as the LOWEST-precedence layer (any user/imported-lib
    // declaration of the same name shadows it; see program:withImportedFunctions:).
    // The 6502 has no libc.so and is unaffected.
    if (_options.useArm9Backend)
        {
        NSString* libc = [self resolveLibcLibrary];
        if (libc && ![cLibPaths containsObject:libc])
            [cLibPaths addObject:libc];
        // No libc.so on the search path is almost always a missing -L, and the
        // symptom is baffling: the auto-import silently finds nothing, and the
        // first error the user sees is `Call to undeclared function 'snprintf'`
        // pointing INTO support/arm9/lib/Stdio.xc — a file they did not write and
        // that is not wrong. Say what actually happened instead. A warning, not an
        // error: a freestanding arm9 program that touches no C function still links.
        if (!libc && !_arm9LibcWarned)
            {
            _arm9LibcWarned = YES;
            fprintf(stderr, "xcc: warning: arm9: no libc.so found on the library "
                            "search path — C functions (snprintf, calloc, write, …) "
                            "will not resolve, and the standard library will fail to "
                            "compile. Pass -L <loader build dir> or set "
                            "XTC_ARM9_SYSROOT.\n");
            }
        }
    NSArray<XTDwarfInterface*>* importedLibs = [self readMetadataImports:cLibPaths];

    // ── Parse ────────────────────────────────────────────────────────────
    XTTypeTable* tt = [[XTTypeTable alloc] init];
    [self injectImportedTypes:importedLibs intoTypeTable:tt];
        // Register the unit's forward type declarations BEFORE the xtc interface
        // import: an imported interface legitimately names ambient types now
        // (String — the platform-prelude surface, task #36), and resolving those
        // to the SAME placeholder objects the parse later fills keeps type
        // identity — and the layout numbering downstream — identical to a
        // source-only compile. Idempotent: the real parse's own prescan skips
        // names already registered. (After the C metadata injection, so the C
        // import keeps its established registration order.)
        {
        XTParser* prescan = [[XTParser alloc] initWithTokens:tokens
                                                   typeTable:tt
                                                 diagnostics:_diagnostics];
        [prescan prescanForwardTypeDeclarations];
        }
    // Reconstruct each imported xtc module's declarations (classes/protocols/
    // enums) into the type table; collect the decl nodes to prepend after parse.
    NSMutableArray<XTASTNode*>* importedXtcDecls = [NSMutableArray array];
    // A library's public globals (#1635): name -> the library's declaration,
    // and the library's file, which a conflicting declaration names.
    NSMutableDictionary<NSString*, XTVariableDeclNode*>* importedGlobals = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSString*>* importedGlobalLib = [NSMutableDictionary dictionary];
    _libGlobals = nil;
    _objImportNames = [NSMutableSet set];
    // The tensor classes an imported interface names: each module writes its
    // own (a library's interface does not carry them), so the client writes
    // them too, and they are classes before the interface is read.
    NSMutableArray<NSString*>* ifaceTensors = [NSMutableArray array];
    for (NSString* json in xtcLibJsons)
        for (NSString* nm in [XTCompilerDriver tensorNamesInText:json])
            if (![ifaceTensors containsObject:nm])
                [ifaceTensors addObject:nm];
    for (NSString* nm in ifaceTensors)
        if (![tt typeForName:nm])
            [tt registerType:[[XTType alloc] initWithKind:XTTypeKindClass displayName:nm] forName:nm];
    NSMutableDictionary* impProtoSlots = [NSMutableDictionary dictionary];
    NSMutableDictionary* impMethodSlots = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSString*>* importedFrom = [NSMutableDictionary dictionary];
    // Each library's free functions, for the parse's own-index summaries
    // (#1774).
    NSMutableArray<NSArray<XTFunctionDeclNode*>*>* libFnDecls = [NSMutableArray array];
    for (NSUInteger li = 0; li < xtcLibJsons.count; li++)
        {
        NSString* json = xtcLibJsons[li];
        NSArray<XTASTNode*>* libDecls =
            [XTInterfaceImporter declarationsFromJSON:json
                                        intoTypeTable:tt];
        // The standard-library files the unit takes from this library: all
        // each declares, from `bindableDecls`, as the library's own (#1762).
        // As the port.
        NSMutableArray<NSString*>* takenJsons = [NSMutableArray array];
        if (_takenStd[xtcLibPaths[li].lastPathComponent].count)
            {
            NSDictionary* troot = [XTInterfaceImporter rootFromJSON:json];
            NSDictionary* bd = [troot[@"bindableDecls"] isKindOfClass:[NSDictionary class]] ? troot[@"bindableDecls"] : nil;
            NSMutableArray<XTASTNode*>* all = [libDecls mutableCopy];
            for (NSString* n in _takenStd[xtcLibPaths[li].lastPathComponent])
                {
                if (![bd[n] isKindOfClass:[NSDictionary class]])
                    continue;
                NSString* tj = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:bd[n] options:0 error:NULL]
                                                     encoding:NSUTF8StringEncoding];
                [takenJsons addObject:tj];
                [all addObjectsFromArray:[XTInterfaceImporter declarationsFromJSON:tj intoTypeTable:tt]];
                }
            libDecls = all;
            }
        {
        NSMutableArray<XTFunctionDeclNode*>* fns = [NSMutableArray array];
        for (XTASTNode* d in libDecls)
            if ([d isKindOfClass:[XTFunctionDeclNode class]])
                [fns addObject:(XTFunctionDeclNode*)d];
        [libFnDecls addObject:fns];
        }
        [XTInterfaceImporter noteHiddenFromJSON:json library:xtcLibPaths[li].lastPathComponent];
        // An object's (-c) interface is no DLL's (#1784): its globals and its
        // checks are linked with the program, so they have no import-table
        // slot and are reached directly. As the port.
        if ([xtcLibPaths[li] hasSuffix:@".xtc.iface"])
            {
            NSDictionary<NSString*, NSString*>* gtypes = [XTInterfaceImporter globalTypesFromJSON:json];
            for (NSString* g in gtypes)
                {
                [_objImportNames addObject:g];
                [_objImportNames addObject:[XTInterfaceImporter globalAbiSymbol:g type:gtypes[g]]];
                }
            NSDictionary* oroot = [XTInterfaceImporter rootFromJSON:json];
            [_objImportNames addObjectsFromArray:[XTInterfaceImporter classLayoutSymbolsFromRoot:oroot].allValues];
            }
        // …and which library declared each class, which a redefinition of it
        // names (#1697). As the port.
        for (XTASTNode* d in libDecls)
            {
            if ([d isKindOfClass:[XTClassDeclNode class]] && !importedFrom[((XTClassDeclNode*)d).className])
                importedFrom[((XTClassDeclNode*)d).className] = xtcLibPaths[li].lastPathComponent;
            if ([d isKindOfClass:[XTVariableDeclNode class]] && ((XTVariableDeclNode*)d).isInterfaceImport
                && !importedGlobals[((XTVariableDeclNode*)d).varName])
                {
                importedGlobals[((XTVariableDeclNode*)d).varName] = (XTVariableDeclNode*)d;
                importedGlobalLib[((XTVariableDeclNode*)d).varName] = xtcLibPaths[li].lastPathComponent;
                }
            }
        // wasm32 multi-module (W2): a library symbol resolves as a wasm
        // import in the LIBRARY's package (`libX.wasm` → package "X"), so
        // the loader can wire each call to that library's exports. Stamp
        // the package on every reconstructed function/class — it rides into
        // the IR as pkg_<X> attributes (§6's plumbing, reused verbatim).
        if (_options.useWasm32Backend)
            {
            NSString* stem = xtcLibPaths[li].lastPathComponent; // libX.wasm
            if ([stem hasPrefix:@"lib"])
                stem = [stem substringFromIndex:3];
            stem = stem.stringByDeletingPathExtension;
            for (XTASTNode* d in libDecls)
                {
                if ([d isKindOfClass:[XTFunctionDeclNode class]])
                    ((XTFunctionDeclNode*)d).importPackage = stem;
                else if ([d isKindOfClass:[XTClassDeclNode class]])
                    ((XTClassDeclNode*)d).importPackage = stem;
                }
            }
        [importedXtcDecls addObjectsFromArray:libDecls];
        // The library's vtable numbering, which we must adopt rather than re-derive.
        NSDictionary* sl = [XTInterfaceImporter slotsFromJSON:json];
        [impMethodSlots addEntriesFromDictionary:(sl[@"methodSlots"] ?: @{})];
        // AMBIENT slots: the numbers a library assumed for the prelude
        // classes. Under shared-everything wasm the app and the library each
        // emit their own `String$vtbl` and each dispatches on objects the
        // other created, so the layouts have to agree and the library's is
        // already fixed (bug 091). Every other target has the same problem one
        // step removed: a client class that derives from Object is laid out by
        // the client, and a library's `a.equals(b)` on an `Object*` reads the
        // library's slot for Object.equals out of it (bug 266). A library
        // numbers the prelude per class, from each class's ancestry alone, so
        // two libraries agree and a client program adopts the numbers. A
        // library build numbers them the same way itself and does not need to.
        BOOL clientProgram = !(_options.emitLib || _options.compileOnly || _options.linkJoinsXcObjects) &&
                             (_options.useArm64Backend || _options.useX86_64Backend || _options.useWin64Backend
                              || _options.useArm9Backend);
        if (_options.useWasm32Backend || clientProgram)
            {
            NSDictionary* amb = sl[@"ambientSlots"] ?: @{};
            for (NSString* l in amb)
                {
                NSNumber* prev = impMethodSlots[l];
                // Two libraries that assumed different layouts for the same
                // ambient class cannot both be satisfied; choosing one quietly
                // reproduces 091 for the other. Say so at build time.
                if (prev && ![prev isEqualToNumber:amb[l]])
                    {
                    [_diagnostics emitError:[NSString stringWithFormat:
                                                          @"imported libraries disagree about the vtable slot of "
                                                          @"'%@' (%@ vs %@); they were built against different "
                                                          @"ambient layouts and cannot be linked together",
                                                          l, prev, amb[l]]
                                         at:nil];
                    continue;
                    }
                impMethodSlots[l] = amb[l];
                }
            }
        for (NSString* pn in (sl[@"protocolSlots"] ?: @{}))
            impProtoSlots[pn] = sl[@"protocolSlots"][pn];
        // …and the slots of the files the unit takes from it (#1762), after
        // the library's own, as the port reads them.
        for (NSString* tj in takenJsons)
            {
            NSDictionary* tsl = [XTInterfaceImporter slotsFromJSON:tj];
            [impMethodSlots addEntriesFromDictionary:(tsl[@"methodSlots"] ?: @{})];
            for (NSString* pn in (tsl[@"protocolSlots"] ?: @{}))
                impProtoSlots[pn] = tsl[@"protocolSlots"][pn];
            }
        }
    XTParser* parser = [[XTParser alloc] initWithTokens:tokens
                                              typeTable:tt
                                            diagnostics:_diagnostics];
    // The operators of their own shape (`:operator(self ** o)`) that imported
    // classes and protocols define, so the parse reads them as it reads the
    // unit's own.
    [parser addImportedOperatorShapes:importedXtcDecls];
    // What the imported interfaces say of blocks (#1622).
    [parser addImportedBlockBases:tt.importedBlockBases fnReturns:tt.importedBlockFnRets];
    // An xc library's own-index writers (#1774), by name, for the parse's
    // lifting, and the numeric results of its pure functions and such
    // writers; every other imported function is none. As the port.
    {
    NSString* ocpu = [_options effectiveTarget].cpu;
    BOOL ownTarget = [ocpu isEqualToString:@"arm64"] || [ocpu isEqualToString:@"x86_64"];
    for (NSUInteger li = 0; li < libFnDecls.count && li < xtcLibJsons.count && li < xtcLibPaths.count; li++)
        {
        BOOL ownLib = ownTarget && [XTInterfaceImporter abiFromJSON:xtcLibJsons[li]] && ![xtcLibPaths[li] hasSuffix:@".xtc.iface"];
        NSMutableSet<NSString*>* summarised = [NSMutableSet set];
        NSDictionary<NSString*, NSArray<NSNumber*>*>* named =
            ownLib ? [XTInterfaceImporter ownIndexNamedFromJSON:xtcLibJsons[li] summarised:summarised] : nil;
        for (XTFunctionDeclNode* fd in libFnDecls[li])
            {
            if (!fd.funcName)
                continue;
            [parser addOwnIndex:fd.funcName pairs:(ownLib ? named[fd.funcName] : nil)];
            if (ownLib && [summarised containsObject:fd.funcName])
                [parser addImportedFnRet:fd.funcName type:fd.returnTypes.firstObject];
            }
        }
    for (XTDwarfInterface* iface in importedLibs)
        for (XTDwarfFunction* fn in iface.functions)
            if (fn.name)
                [parser addOwnIndex:fn.name pairs:nil];
    }
    parser.tensorReady = _tensorImport;
    parser.importedTensorNames = ifaceTensors;
    parser.tensorKernels = _tensorKernels;
    parser.tensorRegions = _tensorRegions;
    // Loops become blocks only where a block has threads to run on: the
    // arm64, x86-64, win64 and wasm32 back ends. On xt6502, the Atari and
    // arm9 a block runs serially, and the lifting only moves the loop's code.
    // Mirrored in the port (Frontend).
    parser.parAuto = _options.parAuto && [_options effectiveTarget].threads;
#ifndef __APPLE__
    // An Apple target from another host: the par runtime it would import
    // needs the SDK's frameworks (Metal, CoreFoundation), which this host has
    // not, so its loops stay loops. Mirrored in the port.
    if ([_options.effectiveTarget.os isEqualToString:@"macos"] || [_options.effectiveTarget.os isEqualToString:@"ios"])
        parser.parAuto = NO;
#endif
    parser.parDeviceDefault = _options.parDeviceDefault;
    parser.parNoFuse = _options.noParFuse;
    parser.parNoChain = _options.noParChain;
    parser.parRuntimeHidden = [XTInterfaceImporter hidesStdFile:@"Par.xc"];
    // XC_PAR_AUTO_TRACE=1: a line on stderr for each loop --par-style=auto
    // looks at, what it decided and why. Mirrored in the port.
    const char* trace = getenv("XC_PAR_AUTO_TRACE");
    parser.parAutoTraceOn = trace && trace[0] && strcmp(trace, "0") != 0;
    parser.webModules = _options.useWasm32Backend;
    parser.pluginAbi = _options.pluginAbi;
    parser.goalDefault = _goalDirective ? _goalDirective : _options.goalDefault;
    parser.libraryFiles = _libraryFiles;
    parser.defaultPointerPlacement = arm64
                                         ? XTPointerPlacementMain
                                         : XTPointerPlacementHeap;
    XTProgramNode* ast = nil;
    ast = [parser parse];
    _blockFirstFiles = [parser blockFirstFiles];
    // The parse found it needs something more (the par runtime, the matmul
    // kernels, TensorStorage.xc, Memory.xc): start again with it.
    if ([self wantsAnotherPass:parser ast:ast])
        {
        [_diagnostics truncateToCount:diagMark];
        return [self frontendPassForFile:inputFile];
        }
    // XC_PAR_AUTO_TRACE is printed by the pass that is kept: here when the
    // parse fails, else after sema's own start-again below (a small float, a
    // `%@` or a class-name call started the unit again after the trace had
    // been printed, so every loop was listed twice). As the port.
    if (!ast || _diagnostics.hasFatalError)
        {
        for (NSString* line in parser.parAutoTrace)
            fprintf(stderr, "%s\n", line.UTF8String);
        [_diagnostics printAll];
        return nil;
        }

    // Prepend imported function prototypes (body == nil → external symbols
    // the backend emits as `bl <cname>` and the dynamic linker resolves).
    // Only protos for symbols actually NAMED in the source are injected — a
    // library exports hundreds of functions, but the program references a
    // handful; pulling in only the referenced ones keeps the IR lean (the
    // same selectivity a linker applies). The token identifier set is a safe
    // over-approximation of "referenced symbols".
    NSMutableSet<NSString*>* usedNames = [NSMutableSet set];
    for (XTToken* t in tokens)
        {
        if (t.type == XTTokenIdentifier && t.value.length)
            [usedNames addObject:t.value];
        }
    ast = [self program:ast withImportedFunctions:importedLibs usedNames:usedNames];
    ast = [self program:ast withImportedEnumConstants:importedLibs];

    // Prepend the reconstructed xtc-library declarations so sema sees the imported
    // classes/protocols/enums (their method bodies are nil — external, in the .so).
    if (importedXtcDecls.count > 0)
        {
        // A library compiles its own imports IN, so its interface can describe
        // the very declarations the client ALSO imports by source: the metadata
        // proto for Stdio's `_putc` meeting the source definition of `_putc`.
        // Same symbol, same types, and the .so satisfies the proto at load —
        // the one collision that is guaranteed benign, and it fired as
        // "Redefinition of '_putc' with same parameter types" on the first
        // out-of-tree library client (XG bug 024). Merge it the way a C
        // prototype meets its definition: the LOCAL declaration wins and the
        // imported proto is dropped. Matched by full parameter signature for
        // functions — a mismatched pair stays, and overloads exactly as two
        // source declarations would. Enums merge by NAME (their members are
        // compile-time constants; a local re-parse of the same source is the
        // same constants), or sema's "Duplicate enum name" fires on the same
        // benign shape. Classes already merge by construction: classesByName
        // is written in declaration order, so the local class, parsed after
        // these prepended imports, wins.
        NSMutableDictionary<NSString*, XTFunctionDeclNode*>* localFnSigs = [NSMutableDictionary dictionary];
        NSMutableSet<NSString*>* localEnums = [NSMutableSet set];
        for (XTASTNode* d in ast.declarations)
            {
            if ([d isKindOfClass:[XTFunctionDeclNode class]])
                {
                XTFunctionDeclNode* fn = (XTFunctionDeclNode*)d;
                NSMutableArray<NSString*>* ps = [NSMutableArray array];
                for (XTParamNode* p in fn.parameters)
                    [ps addObject:p.paramType.displayName ?: @""];
                localFnSigs[[NSString stringWithFormat:@"%@(%@)",
                                                       fn.funcName, [ps componentsJoinedByString:@","]]] = fn;
                }
            else if ([d isKindOfClass:[XTEnumDeclNode class]])
                {
                [localEnums addObject:((XTEnumDeclNode*)d).enumName];
                }
            }
        NSMutableArray<XTASTNode*>* keptImports = [NSMutableArray array];
        for (XTASTNode* d in importedXtcDecls)
            {
            if ([d isKindOfClass:[XTFunctionDeclNode class]])
                {
                XTFunctionDeclNode* fn = (XTFunctionDeclNode*)d;
                NSMutableArray<NSString*>* ps = [NSMutableArray array];
                for (XTParamNode* p in fn.parameters)
                    [ps addObject:p.paramType.displayName ?: @""];
                NSString* sig = [NSString stringWithFormat:@"%@(%@)",
                                                           fn.funcName, [ps componentsJoinedByString:@","]];
                XTFunctionDeclNode* local = localFnSigs[sig];
                if (local)
                    {
                    // A local prototype standing in for a wasm library's
                    // function is still that library's import: it takes the
                    // package, or the program imported `env.<name>`, which no
                    // host supplies (#648).
                    if (!local.body && !local.importPackage.length && fn.importPackage.length)
                        local.importPackage = fn.importPackage;
                    continue;
                    }
                }
            else if ([d isKindOfClass:[XTEnumDeclNode class]])
                {
                // Two imported interfaces can both carry an enum (each library
                // compiled the same source in): the first one stands, as the
                // port's reader keeps it.
                if ([localEnums containsObject:((XTEnumDeclNode*)d).enumName])
                    continue;
                [localEnums addObject:((XTEnumDeclNode*)d).enumName];
                }
            [keptImports addObject:d];
            }
        importedXtcDecls = keptImports;
        }
    if (importedXtcDecls.count > 0)
        {
        // Guard: a client must not re-declare a protocol it imports. The itable
        // slots come from the ONE exported declaration (the library's numbering,
        // adopted above), so a local copy would silently drift them — the exact
        // failure the XG-NIB slot-consistency rule exists to prevent. Refuse a
        // local protocol whose name an imported library already declares.
        NSMutableSet<NSString*>* importedProtos = [NSMutableSet set];
        for (XTASTNode* d in importedXtcDecls)
            if ([d isKindOfClass:[XTProtocolDeclNode class]])
                [importedProtos addObject:((XTProtocolDeclNode*)d).protocolName];
        NSMutableArray<XTASTNode*>* localDecls = [NSMutableArray array];
        // A library's public global (#1635) the unit declares itself: its own
        // `extern` with the library's type is that declaration again, and
        // stands for it; another type, or a definition, is a second variable
        // of the library's name. As the port's ownGlobalMeets.
        NSMutableSet<NSString*>* ownGlobals = [NSMutableSet set];
        _libGlobals = [NSSet setWithArray:importedGlobals.allKeys];
        for (XTASTNode* d in ast.declarations)
            {
            if (![d isKindOfClass:[XTVariableDeclNode class]])
                continue;
            XTVariableDeclNode* v = (XTVariableDeclNode*)d;
            XTVariableDeclNode* lib = importedGlobals[v.varName];
            if (!lib || v.isInterfaceImport)
                continue;
            [ownGlobals addObject:v.varName];
            NSString* libName = importedGlobalLib[v.varName];
            if (!v.isExternalGlobal || v.initialiser)
                [_diagnostics emitError:[NSString stringWithFormat:@"'%@' is a global of %@; this defines it again",
                                                                   v.varName, libName]
                                     at:d.location];
            else if (![v.declaredType.displayName isEqualToString:lib.declaredType.displayName])
                [_diagnostics emitError:[NSString stringWithFormat:@"'%@' is a %@ in %@; this declares it a %@",
                                                                   v.varName, lib.declaredType.displayName, libName,
                                                                   v.declaredType.displayName ?: @"?"]
                                     at:d.location];
            }
        if (ownGlobals.count)
            {
            NSMutableArray<XTASTNode*>* kept = [NSMutableArray array];
            for (XTASTNode* d in importedXtcDecls)
                if (!([d isKindOfClass:[XTVariableDeclNode class]] && ((XTVariableDeclNode*)d).isInterfaceImport
                      && [ownGlobals containsObject:((XTVariableDeclNode*)d).varName]))
                    [kept addObject:d];
            importedXtcDecls = kept;
            }
        for (XTASTNode* d in ast.declarations)
            {
            if ([d isKindOfClass:[XTProtocolDeclNode class]] &&
                [importedProtos containsObject:((XTProtocolDeclNode*)d).protocolName])
                {
                [_diagnostics emitError:[NSString stringWithFormat:
                                                      @"'%@' redeclares an imported protocol; import it instead of re-declaring "
                                                      @"it (a local copy would drift its itable slots)",
                                                      ((XTProtocolDeclNode*)d).protocolName]
                                     at:d.location];
                continue; // drop the local copy; keep the imported one
                }
            [localDecls addObject:d];
            }
        NSMutableArray<XTASTNode*>* merged = [importedXtcDecls mutableCopy];
        [merged addObjectsFromArray:localDecls];
        ast = [[XTProgramNode alloc] initWithDeclarations:merged location:ast.location];
        if (_diagnostics.errorCount > 0)
            {
            [_diagnostics printAll];
            return nil;
            }
        }
    // A program's own `extern` of a global a wasm library defines resolves in
    // that library's package, as its functions do: without it the program
    // imported `env.__addr_<name>`, which no host supplies (#648).
    if (_options.useWasm32Backend)
        for (NSUInteger li = 0; li < xtcLibJsons.count && li < xtcLibPaths.count; li++)
            {
            NSSet<NSString*>* globals = [XTInterfaceImporter globalNamesFromJSON:xtcLibJsons[li]];
            if (globals.count == 0)
                continue;
            NSString* stem = xtcLibPaths[li].lastPathComponent;
            if ([stem hasPrefix:@"lib"])
                stem = [stem substringFromIndex:3];
            stem = stem.stringByDeletingPathExtension;
            for (XTASTNode* d in ast.declarations)
                if ([d isKindOfClass:[XTVariableDeclNode class]] && ((XTVariableDeclNode*)d).isExternalGlobal &&
                    !((XTVariableDeclNode*)d).initialiser && [globals containsObject:((XTVariableDeclNode*)d).varName])
                    ((XTVariableDeclNode*)d).importPackage = stem;
            }

    // XG-NIB (2): a class with any `outlet` field or `:action` method auto-conforms
    // to the binding protocol — synthesise setOutlet/wireAction, a per-module
    // factory, and the mod-init that registers it. Runs before sema so the
    // synthesised methods are what conformance checking sees.
    // `:packed` strict-alignment warning (blewit item 3 follow-up). A packed
    // struct declares BYTE-COMPATIBILITY intent, and a multi-byte field at an
    // offset that is not a multiple of its width is exactly what a
    // strict-alignment target faults on when the field is accessed whole:
    // the 68000 traps on any odd word/long access, and ARMv7's LDRD/STRD
    // pairs fault below 4-byte alignment however tolerant plain LDR/STR are.
    // A WARNING, not an error — "packed as much as you can" stays the rule,
    // the layout is emitted as declared, and -Wno-packed-align silences it.
    if (_options.useArm9Backend || _options.m68kPlatform)
        {
        NSString* tgt = _options.useArm9Backend ? @"arm9" : @"m68k";
        for (XTASTNode* d in ast.declarations)
            {
            XTStructDeclNode* sd = nil;
            NSString* tyName = nil;
            if ([d isKindOfClass:[XTStructDeclNode class]])
                {
                sd = (XTStructDeclNode*)d;
                tyName = sd.structName;
                }
            else if ([d isKindOfClass:[XTTypedefNode class]])
                {
                sd = ((XTTypedefNode*)d).structDecl;
                tyName = ((XTTypedefNode*)d).aliasName;
                }
            if (!sd || !sd.isPacked || !tyName.length)
                continue;
            XTType* ty = [tt typeForName:tyName];
            if (![ty isKindOfClass:[XTStructType class]])
                continue;
            for (XTStructField* f in ((XTStructType*)ty).fields)
                {
                NSUInteger w = f.fieldType.byteWidth;
                BOOL pow2 = w && ((w & (w - 1)) == 0);
                if (w > 1 && pow2 && (f.byteOffset % w) != 0)
                    {
                    [_diagnostics emitWarning:[NSString stringWithFormat:
                                                            @"':packed' struct '%@' places '%@' (%lu bytes) at offset %lu, "
                                                            @"which %@ may fault on when accessed whole — reorder or pad "
                                                            @"the fields, or pass -Wno-packed-align",
                                                            tyName, f.fieldName, (unsigned long)w,
                                                            (unsigned long)f.byteOffset, tgt]
                                     category:XTWarnPackedAlign
                                           at:sd.location];
                    }
                }
            }
        }

    ast = [XTDesignableSynthesis run:ast
                           typeTable:tt
                               arm64:arm64
                         diagnostics:_diagnostics];
    if (_diagnostics.errorCount > 0)
        {
        [_diagnostics printAll];
        return nil;
        }

    // #9: on a backend that carries the conformance itable, provide the runtime
    // helper the `(P@ ?)obj` downcast lowers to. Injected before sema so it is
    // analysed like user code; dead-function-elim drops it when unused. (Gated on
    // _options — the XTIRLowering flags are set later, at sema setup.)
    if ([_options effectiveTarget].itables)
        {
        ast = [self injectConformanceHelper:ast typeTable:tt arm64:arm64];
        if (_diagnostics.errorCount > 0)
            {
            [_diagnostics printAll];
            return nil;
            }
        }

    // Runtime class names (className / newInstanceOfClass): the per-module
    // tables, before sema like the helpers above. `namesSwitch`: a call to
    // either method would change them (see after sema).
    BOOL namesSwitch = NO;
    ast = [self injectClassNames:ast
                      classNames:_classNamesUsed
                      ifaceJsons:xtcLibJsons
                      ifacePaths:xtcLibPaths
                       typeTable:tt
                           arm64:arm64
                      switchable:&namesSwitch];
    if (_diagnostics.errorCount > 0)
        {
        [_diagnostics printAll];
        return nil;
        }
    // The class-layout check between a library and its clients (#1572).
    // Their pure functions and methods (#1589): symbol -> the marker the
    // library defines for it. Only where a loader checks the markers. As the
    // port.
    NSMutableDictionary<NSString*, NSString*>* pureImports = [NSMutableDictionary dictionary];
    // Their own-index writers (#1774): symbol -> the marker, and symbol ->
    // the pairs (pointer argument, index argument), flat. As the port.
    NSMutableDictionary<NSString*, NSString*>* ownIdxImports = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* ownIdxSums = [NSMutableDictionary dictionary];
    {
    NSString* pcpu = [_options effectiveTarget].cpu;
    BOOL pureTarget = [pcpu isEqualToString:@"arm64"] || [pcpu isEqualToString:@"x86_64"];
    NSMutableArray<NSString*>* abiLibs = [NSMutableArray array];
    NSMutableArray<NSString*>* abiIds = [NSMutableArray array];
    for (NSUInteger li = 0; li < xtcLibJsons.count && li < xtcLibPaths.count; li++)
        {
        NSString* mp = xtcLibPaths[li];
        if ([mp hasSuffix:@".xtc.iface"])
            continue;
        [abiLibs addObject:mp];
        NSString* abi = [XTInterfaceImporter abiFromJSON:xtcLibJsons[li]];
        [abiIds addObject:abi ?: @""];
        if (pureTarget && abi)
            for (NSString* ps in [XTInterfaceImporter pureSymbolsFromJSON:xtcLibJsons[li]])
                pureImports[ps] = [NSString stringWithFormat:@"__xcc_pure_%@_%@", abi, ps];
        if (pureTarget && abi)
            {
            NSDictionary<NSString*, NSArray<NSNumber*>*>* oi = [XTInterfaceImporter ownIndexSymbolsFromJSON:xtcLibJsons[li]];
            for (NSString* os in oi)
                {
                ownIdxImports[os] = [NSString stringWithFormat:@"__xcc_ownidx_%@_%@", abi, os];
                ownIdxSums[os] = oi[os];
                }
            }
        }
    ast = [self injectClassAbi:ast libraries:abiLibs ids:abiIds typeTable:tt arm64:arm64];
    // …and of each library global the unit names (#1635).
    if (ast)
        ast = [self injectGlobalAbi:ast tokens:tokens libJsons:xtcLibJsons libPaths:xtcLibPaths typeTable:tt arm64:arm64];
    if (!ast)
        exit(1);
    }

    // Record which libraries are actually needed at link time: a library is
    // DT_NEEDED only if the source references at least one of its symbols
    // (matching --as-needed). The dispatcher links these .so paths so the ELF
    // records DT_NEEDED from each DT_SONAME.
    NSMutableArray<NSString*>* needed = [NSMutableArray array];
    for (XTDwarfInterface* iface in importedLibs)
        {
        if (iface.sourcePath.length == 0)
            continue;
        BOOL referenced = NO;
        for (XTDwarfFunction* fn in iface.functions)
            {
            if ([usedNames containsObject:fn.name])
                {
                referenced = YES;
                break;
                }
            }
        if (referenced && ![needed containsObject:iface.sourcePath])
            [needed addObject:iface.sourcePath];
        }
    // Explicitly #imported C libraries (system import libs with no interface) are
    // always linked — the user named them and declared their functions by hand.
    for (NSString* p in explicitCLibs)
        if (![needed containsObject:p])
            [needed addObject:p];
    // An imported xtc library is always DT_NEEDED — the app #imported it to use
    // its classes, and its method bodies resolve against the .so.
    [needed addObjectsFromArray:xtcLibPaths];
    // `#import`ed system frameworks: the dispatcher links each as -framework.
    [needed addObjectsFromArray:frameworkImports];
    // …and the libRuntime it took for one (win64), so the dispatcher knows.
    if (_tookPendingRuntime && ![needed containsObject:_options.runtimeLibFile])
        [needed addObject:_options.runtimeLibFile];
    _neededLibraryPaths = [needed copy];

    // ── Semantic analysis ───────────────────────────────────────────────
    // Any type an imported interface NAMED but that we could not resolve is a hard
    // error. Printing to stderr and carrying on emits a program built on a type we
    // silently replaced with `void` — the very habit these fixes exist to kill.
    for (NSString* bad in [XTInterfaceImporter drainUnresolvedTypeNames])
        {
        // A name THIS unit declares is not unresolved — the parse binds it and
        // the metadata/source merge (#1077) reconciles the records. With the
        // ambient platform surface (task #36) this is the NORM: every module's
        // interface legitimately names String in a signature, and every
        // consumer's prelude declares it. Only a name the unit never declares
        // stays what this error exists for: a type silently about to become
        // void.
        NSString* asClass = [NSString stringWithFormat:@"class %@", bad];
        NSString* asProto = [NSString stringWithFormat:@"protocol %@", bad];
        BOOL declaredHere = NO;
        for (NSString* probe in @[ asClass, asProto ])
            {
            NSRange r = [expanded rangeOfString:probe];
            while (r.location != NSNotFound)
                {
                NSUInteger after = r.location + r.length;
                unichar c = after < expanded.length ? [expanded characterAtIndex:after] : ' ';
                if (!isalnum(c) && c != '_' && c != '$')
                    {
                    declaredHere = YES;
                    break;
                    }
                r = [expanded rangeOfString:probe
                                    options:0
                                      range:NSMakeRange(after, expanded.length - after)];
                }
            if (declaredHere)
                break;
            }
        if (declaredHere)
            continue;
        [_diagnostics emitError:[NSString stringWithFormat:
                                              @"imported library names the type '%@', which could not be resolved. If it "
                                              @"is a C type, the library that defines it must be on the search path (-L); "
                                              @"if it is an xtc type, rebuild the library that exports it.",
                                              bad]
                             at:[XTSourceLocation locationWithFilename:@"<import>" line:0 column:0]];
        }
    if (_diagnostics.hasFatalError)
        {
        [_diagnostics printAll];
        return nil;
        }

    XTSemanticAnalyzer* sema = [[XTSemanticAnalyzer alloc]
        initWithTypeTable:tt
              diagnostics:_diagnostics];
    sema.allocator = _options.allocator;
    sema.importedFrom = importedFrom;
    [sema setForwardClasses:[parser forwardClasses] files:[pp forwardFiles:[parser forwardClasses]]];   // `class X;` (#1755)
    sema.heapBank = arm64 ? 0 : 1;
    // Whole-program devirtualisation is unsound when the program isn't whole,
    // and a `-c` object is no more whole than a `.so`. Compiled as a whole
    // program, a class nothing here overrides gets no vtable at all — and then a
    // client that DOES override it references a `<Class>$vtbl` that exists
    // nowhere, so the program dies at LOAD with "Symbol not found", not at link.
    //
    // The cost is bigger objects: every instance method earns a slot whether or
    // not this translation unit can see an override. That is what correctness
    // costs, and it is the same trade `--emit-lib` already makes.
    //
    // A program whose link takes an xcc object (-Wl,x.o, #654) is numbered the
    // same way. The object carries its own copy of every class it uses, the
    // prelude's included, and the link keeps one definition of each symbol: a
    // String method from one module then fills in or dispatches through the
    // other's `String$vtbl`. Numbered as a whole program, the program's tables
    // hold only the slots it calls itself, at numbers of its own, and the
    // object's call through its slot read past the end of them. Numbered per
    // class, from each class's ancestry, both modules lay every vtable out
    // alike, so either copy serves both.
    sema.libraryBuild = _options.emitLib || _options.compileOnly || _options.linkJoinsXcObjects;
    // NOT the same question. `emittingLibrary` asks "is this compilation THE
    // library?", which a `-c` object is not — it is still part of a final link,
    // and is allowed to extend an imported class (separate-compilation §4.2)
    // where a library is refused. The two were split apart for this.
    sema.emittingLibrary = _options.emitLib;
    // arm9 is the only target that can be linked as multiple modules, and it is the
    // only one where a program-global protocol slot number is unachievable.
    // arm9 AND x86_64 (bug 201): both can link as several independently
    // compiled modules (x86_64 via -c separate compilation), where a
    // program-global protocol slot number is unachievable — dispatch goes
    // through the itable and protocol numbering is not adopted.
    //
    // Bug 266: the same holds for every module that meets another one. On arm64
    // (and iOS and Android), x86_64 and wasm32 a library build, a `-c` object
    // and a program that imports an xtc library each number the protocols they
    // see themselves, and nothing can make the numbers agree for a protocol the
    // library does not declare: a library's `h.hash()` on a client's
    // `Hashable*` read its slot 92 out of a 19-entry client vtable. The itable
    // key (the protocol's name-derived id and the method's declaration index)
    // is derived alike everywhere, so no numbering has to cross the interface.
    // win64 joined them with its DLLs (bug 255).
    BOOL multiModule = sema.libraryBuild || xtcLibJsons.count > 0;
    XTTarget* dispatchRow = [_options effectiveTarget];
    BOOL itableDispatch = dispatchRow.itableAlways || (dispatchRow.itables && multiModule);
    sema.itableProtocols = itableDispatch;
    // `&arr[i]` on an array of instances needs the class-array arena (#636
    // 3b): the rows whose runtime has it (arm64 macOS, iOS, Android and
    // Linux; x86-64 Linux, glibc or -static musl, and Windows). As the port's
    // classArrayPointersOf.
    {
    XTTarget* cr = [_options effectiveTarget];
    BOOL cap = cr && [@[ @"arm64-macos", @"arm64-ios", @"arm64-ios-sim", @"arm64-android", @"arm64-linux", @"x86_64-linux", @"x86_64-linux-musl", @"x86_64-windows", @"wasm32-web" ] containsObject:cr.name]
               || ([cr.name isEqualToString:@"armv7-xtos"] && !_options.noClassArena)
               || [cr.name isEqualToString:@"m68k-tos"] || [cr.name isEqualToString:@"m68030-tos"]
               || [cr.name isEqualToString:@"6502-xt"];
    sema.classArrayPointers = cap;
    [XTIRLowering setClassArrayPointers:cap];
    }
    sema.cPackCarrier = dispatchRow.cPackCarrier ?: @"";
    [XTIRLowering setItableProtocols:itableDispatch];
    // The race-free static-init once rides the SAME switch as atomic ARC: both
    // answer "can two threads touch this at once?", so -f[no-]thread-safe-arc
    // forces both together and neither can be turned on without the other. The
    // default (-1) leaves lowering to decide per module — on exactly when the
    // program declares the thread-spawn primitive (threading.md §9.5).
    [XTIRLowering setThreadSafeStatics:(int)_options.threadSafeARC];
    [XTIRLowering setCPackCarrier:dispatchRow.cPackCarrier];
    // An executable or library of xc alone (the dispatcher's word) that
    // imports no library but xcc's runtime and libraries of xc alone (their
    // interface says `pure`) (#15), as the port's onlyRuntimeLibs.
    {
    BOOL pure = _options.pureProgram;
    for (NSString* p in _neededLibraryPaths)
        {
        if ([p.lastPathComponent hasPrefix:@"libRuntime."])
            continue;
        // Only the standard library imports it (#786): not the program's. A
        // library the driver adds itself (arm9's libc) counts, as the port's
        // libcReferenced does.
        if (_ownLibs && [_seenLibs containsObject:p] && ![_ownLibs containsObject:p])
            continue;
        NSString* json = [p hasPrefix:@"framework:"] ? nil : [XTInterfaceImporter interfaceJSONFromLibrary:p];
        NSDictionary* root = json.length ? [XTInterfaceImporter rootFromJSON:json] : nil;
        id v = [root isKindOfClass:[NSDictionary class]] ? root[@"pure"] : nil;
        if (!([v isKindOfClass:[NSNumber class]] && [v boolValue]))
            pure = NO;
        }
    _pureResolved = pure;
    [XTIRLowering setPureProgram:pure];
    [XTIRLowering setCheckFreed:_options.checkFreed]; // -fcheck-freed (#2000)
    }
    // --migrate=<base>:<to> — sema hides members newer than <base>.
    if (_options.migrateVersions.length)
        {
        NSString* base = [_options.migrateVersions
                             componentsSeparatedByString:@":"]
                             .firstObject;
        [XTSemanticAnalyzer setMigrateBaseVersion:base];
        // ...and exempt the support tree from it (uxkit/025).
        [XTSemanticAnalyzer setMigrateSupportRoot:[self resolveSupportRoot]];
        }
    else
        {
        [XTSemanticAnalyzer setMigrateBaseVersion:nil];
        [XTSemanticAnalyzer setMigrateSupportRoot:nil];
        }
    // Conformance itable on the flat cross-`.so` backends: they dispatch through
    // flat vtable slots (not itables), but a runtime `(P@ ?)obj` conformance
    // downcast still needs the protocol-id list — reachable, cross-module, via the
    // shared vtable. arm9 already carries the full itable; xt6502/m68k keep the
    // compile-time conforming-set (they reject the runtime downcast).
    BOOL vtConforms = (_options.useArm64Backend || _options.useX86_64Backend || _options.useWin64Backend || _options.useWasm32Backend);
    [XTIRLowering setVtableConforms:vtConforms];
    sema.vtableConforms = vtConforms;
    // Runtime-ancestry vtables (a parent link at entry 0 + the walking downcast) are
    // for the backends that link separate shared objects and so must recognise a
    // subclass defined in another module. xt6502 (banked 3-byte pointers) and m68k do
    // not — they keep the parent-free vtable and the compile-time-subtree downcast.
    [XTIRLowering setVtableAncestry:(_options.useArm9Backend || _options.useArm64Backend || _options.useX86_64Backend || _options.useWin64Backend || _options.useWasm32Backend)];
    // The 8-byte instance header and the vtable's dealloc word, where the
    // target row says its runtime has them (compact-object-header.md).
    [XTIRLowering setCompactObjects:[_options effectiveTarget].compactObjects];
    // An element of an array of instances carries a tag where the hardware
    // ignores a pointer's top byte (#636 3b): arm64. As the port.
    // Apple's arm64 rows only: Android and arm64 Linux tag heap pointers in
    // the top byte themselves, so there the arena lies below 4 GB and an
    // element pointer is its plain address. As the port.
    [XTIRLowering setTaggedElems:[@[ @"arm64-macos", @"arm64-ios", @"arm64-ios-sim" ] containsObject:[_options effectiveTarget].name]];
    // The Crypto framework's builtins call kernels the back end emits on the
    // arm64 rows (#1794); elsewhere caps is 0. As the port.
    [XTIRLowering setCryptoKernels:[[_options effectiveTarget].cpu isEqualToString:@"arm64"]];
    sema.importedProtocolSlots = impProtoSlots.count ? impProtoSlots : nil;
    sema.importedMethodSlots = impMethodSlots.count ? impMethodSlots : nil;
    sema.tensorKernelsGiven = _tensorKernels;
    // A tensor temporary fused into its reader, when optimising. As the port.
    sema.tensorFuse = _options.optimisationLevel > 0;
    [sema analyzeProgram:ast];
    // On a row whose arena costs its retain and release (#636: arm9), a unit
    // takes the arena only where it may be pointed into: it takes `&arr[i]`,
    // or it is part of a bigger image (no main, -c, a library). As the port.
    // On the ST, whose programs are whole, exactly when ClassArena.xc is in.
    // ...and wasm32, which imports ClassArena.xc on the same rule (#1341).
    BOOL atari = [[_options effectiveTarget].name isEqualToString:@"m68k-tos"] || [[_options effectiveTarget].name isEqualToString:@"m68030-tos"]
                 || [[_options effectiveTarget].name isEqualToString:@"wasm32-web"];
    if (sema.classArrayPointers && atari)
        [XTIRLowering setClassArrayPointers:_classArenaImport];
    // xt6502, whole too: its class-array banks (ca.asm) are linked by
    // reference, so a program that takes `&arr[i]` uses them. As the port.
    if (sema.classArrayPointers && [[_options effectiveTarget].name isEqualToString:@"6502-xt"])
        [XTIRLowering setClassArrayPointers:sema.takesClassElemAddr];
    if (sema.classArrayPointers && [[_options effectiveTarget].name isEqualToString:@"armv7-xtos"])
        {
        BOOL hasMain = NO;
        for (XTASTNode* d in ast.declarations)
            if ([d isKindOfClass:[XTFunctionDeclNode class]] && ((XTFunctionDeclNode*)d).body
                && [((XTFunctionDeclNode*)d).funcName isEqualToString:@"main"])
                hasMain = YES;
        [XTIRLowering setClassArrayPointers:(sema.takesClassElemAddr || !hasMain || _options.compileOnly || _options.emitLib)];
        }
    // The class-name table and HAS_ATFMT are decided by the program: sema saw
    // a call resolve to Object.className() or Object.newInstanceOfClass(), or
    // a format holding `%@`. This pass was built without them, so start again
    // with them.
    BOOL wantNames = namesSwitch && sema.usesClassNames && !_classNamesUsed;
    BOOL wantAt = sema.usesAtFormat && !_atFmtUsed;
    // A small float's operations call FloatPack's routines (and
    // FloatPackKinds' for a pack that is not ieee): imported at the end of the
    // entry file when sema finds one, so a program with none is unchanged.
    NSUInteger wantPack = sema.packRoutines & ~_packRoutines;
    // Tensor expressions: sema read each as a tree; the parse writes their
    // kernels in the next pass.
    NSArray<NSString*>* wantKernels = [XTCompilerDriver tensorKernels:_tensorKernels with:[sema tensorKernelRequests]];
    // The ST's class-array arena (#636): a program that takes `&arr[i]` of a
    // heap array of instances imports ClassArena.xc, so one without is
    // unchanged. As the port.
    BOOL wantArena = atari && sema.takesClassElemAddr && !_classArenaImport;
    if (wantNames || wantAt || wantPack || wantKernels || wantArena)
        {
        _classArenaImport = _classArenaImport || wantArena;
        _classNamesUsed = _classNamesUsed || wantNames;
        _atFmtUsed = _atFmtUsed || wantAt;
        _packRoutines = _packRoutines | wantPack;
        if (wantKernels)
            {
            _tensorKernels = wantKernels;
            // The statements sema read in this pass, for the next parse to
            // write as regions (#2116).
            _tensorRegions = [sema tensorRegionRequests];
            }
        // A tensor's matrix product is a grid block the GPU runtimes run as
        // their tiles: PAR_MATMUL now, not after another parse.
        for (NSString* k in wantKernels)
            if ([k hasPrefix:@"mm:"])
                _parMatmul = YES;
        [_diagnostics truncateToCount:diagMark];
        return [self frontendPassForFile:inputFile];
        }
    // The pass after a demotion (#1709) prints no trace line and keeps none of
    // its own warnings: the pass before it has them, for the same source.
    if (!_parAutoDemoted)
        for (NSString* line in parser.parAutoTrace)
            fprintf(stderr, "%s\n", line.UTF8String);
    if (_diagnostics.hasFatalError)
        {
        // The warnings first, then the errors that stop the build, as the
        // port prints them.
        [_diagnostics warningsFirstFrom:diagMark];
        [_diagnostics printAll];
        return nil;
        }

    // ── IR lowering ──────────────────────────────────────────────────────
    NSString* modName = [inputFile.lastPathComponent stringByDeletingPathExtension];
    XTIRModule* mod = nil;
    // `par` blocks get their Metal source only where Metal exists: macOS on
    // Apple silicon (not iOS for now, not Android).
    // Metal only where it exists: macOS on Apple silicon. The driver runs the
    // front end for Android as arm64 with the android row, so androidTarget
    // alone is not enough to tell.
    BOOL androidBuild = [_options.effectiveTarget.os isEqualToString:@"android"];
    // -fpar-kernels=all: every form, whatever the target, so a worker on
    // another machine (xcd, ParRemote.xc) finds the one its GPU takes.
    BOOL allK = _options.parKernelsAll;
    // The row's kernel forms (the target table): Metal on macOS, PTX for CUDA's
    // driver and SPIR-V for Vulkan on Windows and dynamic glibc Linux (a
    // static musl program can load neither), SPIR-V on Android, WGSL for
    // WebGPU on wasm32. As the port.
    (void)androidBuild;
    NSArray<NSString*>* kinds = _options.effectiveTarget.parKernels;
    // --par-devices=cpu (#1995): no form at all, so every block is built for
    // the CPU's threads, and main locks the runtime to them. As the port.
    BOOL noK = _options.parCpuOnly;
    // …or a library the program links was built so (its interface says
    // `"parDevices": "cpu"`): the program takes the lock too. As the port.
    for (NSString* p in _neededLibraryPaths)
        {
        if (noK || [p hasPrefix:@"framework:"])
            continue;
        NSString* lj = [XTInterfaceImporter interfaceJSONFromLibrary:p];
        NSDictionary* lr = lj.length ? [XTInterfaceImporter rootFromJSON:lj] : nil;
        id pd = [lr isKindOfClass:[NSDictionary class]] ? lr[@"parDevices"] : nil;
        if ([pd isKindOfClass:[NSString class]] && [pd isEqualToString:@"cpu"])
            noK = YES;
        }
    [XTIRParCheck setEmitsMetal:(!noK && (allK || [kinds containsObject:@"metal"]))];
    [XTIRParCheck setEmitsPTX:(!noK && (allK || [kinds containsObject:@"ptx"]))];
    [XTIRParCheck setEmitsSPIRV:(!noK && (allK || [kinds containsObject:@"spirv"]))];
    [XTIRParCheck setEmitsWGSL:(!noK && (allK || [kinds containsObject:@"wgsl"]))];
    [XTIRLowering setParLockCpu:noK];
    [XTIRParCheck setBoundsCheck:_options.boundsCheck];
    [XTIRParCheck setPureImports:(pureImports.count ? pureImports : nil) tag:inputFile];
    [XTIRParCheck setOwnIdxImports:(ownIdxImports.count ? ownIdxImports : nil) sums:(ownIdxImports.count ? ownIdxSums : nil)];
    [XTIRLowering setDebugInfo:_options.debugInfo];
    // x86-64 and arm64 Linux, and Android (arm64 ELF, the same link), lay a
    // global over 4 GB after all other data; arm64 macOS and iOS reserve it at
    // start-up (#646). As the port.
    [XTIRLowering setLargeData:((([_options.effectiveTarget.cpu isEqualToString:@"x86_64"]
                                  || [_options.effectiveTarget.cpu isEqualToString:@"arm64"])
                                 && [_options.effectiveTarget.os isEqualToString:@"linux"])
                                || ([_options.effectiveTarget.cpu isEqualToString:@"arm64"]
                                    && ([_options.effectiveTarget.os isEqualToString:@"android"]
                                        || [_options.effectiveTarget.os isEqualToString:@"macos"]
                                        || [_options.effectiveTarget.os isEqualToString:@"ios"])))];
    [XTIRDbgLoc resetFiles];
    // -g: the program's own source is file 1, which names the compile unit
    // (imports are lowered first and would otherwise take the number).
    if (_options.debugInfo && _options.inputFiles.count > 0)
        [XTIRDbgLoc fileIdForPath:[XTIRDbgLoc canonicalPath:_options.inputFiles.firstObject]];
    // The standard-library files bound to a library's copies (#1762): decided
    // before lowering, so the classes of those built from other sources are
    // lowered as imported ones. As the port.
    _stdBindRecs = [NSMutableDictionary dictionary];
    _stdBindPkg = nil;
    if (!_diagnostics.hasFatalError
        && ![self shareStdlibStateIn:nil program:ast libPaths:xtcLibPaths libJsons:xtcLibJsons libraryBuild:_options.emitLib])
        {
        if (!_stdTakeRestart)
            return nil;
        _stdTakeRestart = NO;
        [_diagnostics truncateToCount:diagMark];
        return [self frontendPassForFile:inputFile];
        }
    if (_stdBindRecs.count)
        bindStdClasses(ast, _stdBindRecs, _stdBindPkg);
    mod = [XTIRLowering lowerProgram:ast
                          moduleName:modName
                         diagnostics:_diagnostics
                       nativeVarargs:[_options effectiveTarget].nativeVarargs
                         boundsCheck:(_options.boundsCheck)];
    // --par-style=auto imported the runtime for loops par-check has now
    // demoted, every one: the unit needs no runtime. Its diagnostics are kept,
    // and it is parsed once more without Par.xc, so it is the program
    // --par-style=cpu builds: no runtime, no warm-up at start (#1709).
    if (mod && !_diagnostics.hasFatalError && _parAutoImport && !_parAutoDemoted && [XTIRParCheck allAutoDemoted])
        {
        _parAutoImport = NO;
        _parAutoDemoted = YES;
        return [self frontendPassForFile:inputFile];
        }
    // Instructions an optimisation pass makes later carry no location of their
    // own; they must not take the last statement's.
    [XTIRDbgLoc setCurrent:nil];
    // The interface's slots and C imports, final now the lowering is done:
    // the load-time checks below read this module's interface (#1784).
    _cLibraryImports = cImportNames;
    _protocolSlots = sema.protocolMethodSlotsForExport;
    _virtualMethodSlots = sema.virtualSlotByLabel;
    if (mod && !_diagnostics.hasFatalError &&
        ![self shareStdlibStateIn:mod program:ast libPaths:xtcLibPaths libJsons:xtcLibJsons libraryBuild:_options.emitLib])
        return nil;
    if (!mod || _diagnostics.hasFatalError)
        {
        [_diagnostics printAll];
        fprintf(stderr, "xcc: IR lowering failed\n");
        return nil;
        }

    // ── Verify ──────────────────────────────────────────────────────────
    NSArray<NSString*>* vErrs = nil;
    BOOL ok = NO;
    ok = [XTIRVerifier verifyModule:mod errors:&vErrs];
    if (!ok)
        {
        fprintf(stderr, "xcc: IR verifier rejected module:\n");
        for (NSString* e in vErrs)
            fprintf(stderr, "  %s\n", e.UTF8String);
        return nil;
        }

    // Flush accumulated non-fatal diagnostics (warnings / notes) on the
    // success path. The error returns above already print before bailing;
    // without this final flush a clean-but-warned compile silently dropped
    // every warning on the new-IR frontend — including the printf
    // format-specifier checks (e.g. `%d` given an i32) that the legacy
    // driver surfaces via its end-of-run printAll.
    if (_parAutoDemoted)
        [_diagnostics truncateToCount:diagMark];
    [_diagnostics printAll];

    _analyzedProgram = ast; // expose for --emit-lib interface serialisation
    return mod;
    }
@end
