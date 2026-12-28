#import <Foundation/Foundation.h>
#import "XTDiagnosticEngine.h"

NS_ASSUME_NONNULL_BEGIN

@interface XTPreprocessor : NSObject

/****************************************************************************\
|* Search paths for #include <file>
\****************************************************************************/
@property(nonatomic) NSArray<NSString*>* includePaths;
/****************************************************************************\
|* For each name, X.xc when a directory of the include path has it: the file
|* the error for using a class only `class X;` declares names (#1755). As the
|* port's forwardFiles.
\****************************************************************************/
- (NSDictionary<NSString*, NSString*>*)forwardFiles:(nullable NSSet<NSString*>*)names;

/****************************************************************************\
|* Search paths for shared-library metadata imports. When `#import <GEM>`
|* (or `"GEM"`) does not resolve to a source file, the preprocessor probes
|* these directories for `libGEM.so` (the -lGEM convention). A hit is a
|* METADATA import — not textually included; instead the resolved `.so`
|* path is recorded in `metadataImports` for the driver to read via DWARF.
\****************************************************************************/
@property(nonatomic) NSArray<NSString*>* libraryPaths;

/****************************************************************************\
|* Ordered shared-library filename extensions for a `<Lib>` metadata import,
|* most-preferred first (e.g. `@[@"dylib", @"so"]` on a macOS/arm64 host,
|* `@[@"so"]` on a Linux target). The driver sets this per target so a stale
|* sibling of the wrong format never wins. Defaults to `.so` then `.dylib`.
\****************************************************************************/
@property(nonatomic) NSArray<NSString*>* sharedLibExtensions;

/****************************************************************************\
|* Third-party library roots (`/opt/xcc/3p`; XCC_3P overrides). Each holds
|* `<vendor>/<arch>/lib<X>.so` plus arch-neutral contract sources in
|* `<vendor>/xc/`. The bare-name library probe consults these BETWEEN the
|* explicit -L dirs and the appended defaults (sysroot); `<vendor/X>` is the
|* qualified form. A hit appends the vendor's `xc/` to `includePaths` for
|* the REST of the translation unit, so a contract file's own quoted
|* imports resolve too. private:docs/Design/third-party-libraries.md.
\****************************************************************************/
@property(nonatomic) NSArray<NSString*>* thirdPartyRoots;

/****************************************************************************\
|* The target arch subdirectory name inside a vendor dir (`arm64`, `arm9`,
|* `x86_64`, `win64`, `atarist`, …) — the same spelling `-A` uses.
\****************************************************************************/
@property(nonatomic, nullable) NSString* targetArchName;
// The target's own directory in the third-party tree, tried before the arch
// one: ios, ios-sim or android (each the arm64 back end, each its own library).
@property(nonatomic, copy, nullable) NSString* targetPlatformName;
// The target reads only interface format v2 (the compact object header): a
// library found with an older or a newer format is skipped with a warning and
// the search goes on (owner, 2026-11-02).
@property(nonatomic) BOOL ifaceNeedsV2;

/****************************************************************************\
|* macOS and iOS: a name that is no source file and no library may be a
|* system FRAMEWORK. `#import <CoreFoundation>` then records
|* `framework:CoreFoundation` among the metadata imports, which the driver
|* links as `-framework CoreFoundation`. It carries no interface: what it
|* declares comes from the program's own bodyless prototypes. The framework is
|* checked in `appleSdkRoot` (its `.tbd`) when there is one, else on the machine.
\****************************************************************************/
@property(nonatomic) BOOL appleFrameworks;
@property(nonatomic, nullable) NSString* appleSdkRoot;

/****************************************************************************\
|* How many leading entries of `libraryPaths` are EXPLICIT -L dirs. The
|* probe runs: explicit -L → third-party roots → the remaining (default)
|* dirs, so a stale sysroot copy cannot shadow a 3p deployment while an
|* explicit -L still wins over everything.
\****************************************************************************/
@property(nonatomic) NSUInteger explicitLibraryPathCount;

/****************************************************************************\
|* A platform prelude imported implicitly before the main source (e.g.
|* `"Platform.xc"`), resolved through the include paths like any quoted
|* `#import`. It carries the system-dependent parts (win64: `#import
|* <user32>`, …) so user source stays platform-agnostic. Processed after the
|* initial `#line`, then line numbering resets to the main file, so it does
|* not shift the user's line numbers. nil = no prelude.
\****************************************************************************/
@property(nonatomic, nullable) NSString* platformPrelude;

/****************************************************************************\
|* A standard-library file the entry file imports as if its first line named
|* it: --par-style=auto's runtime, when the program wraps a loop and did not import
|* it. An ordinary import, not the prelude: nothing ambient. nil = none.
\****************************************************************************/
@property(nonatomic, nullable) NSString* autoImport;

/****************************************************************************|* Standard-library files the entry file imports at its end, `;`-separated:
|* the small floats' routines (FloatPack.xc, FloatPackKinds.xc), which the
|* driver asks for when sema finds the program uses a small float. nil = none.
\****************************************************************************/
@property(nonatomic, nullable) NSString* tailImport;
/// Building libRuntime: the files it carries for plugin hosts and their
/// plugins alone (#1853), imported after everything else, and the standard-
/// library files they brought that it did not carry already (absolute path ->
/// name, as stdlibFiles). As the port's setSharedTail / sharedImports.
@property(nonatomic, copy, nullable) NSArray<NSString*>* sharedTail;
@property(nonatomic, readonly, copy) NSDictionary<NSString*, NSString*>* sharedStdlibFiles;
/// The tailImport for sema's packRoutines bits (1 FloatPack.xc, 2
/// FloatPackKinds.xc).
+ (NSString*)packTailImport:(NSUInteger)routines;

// Every file the implicit platform prelude pulled in (standardized absolute
// paths). The interface serializer excludes declarations that originate here:
// the ambient surface is EVERY unit's, so a module's .xtc.iface must not
// re-export it — a consumer's own prelude then collides with the metadata
// (task #36: mod-shape's iface carried Object…Url and use-plain's prelude
// redeclared protocol Comparable against it).
@property(nonatomic, readonly) NSSet<NSString*>* preludeFiles;

/****************************************************************************\
|* The standard library's directories (support/<plat>/lib, support/generic/
|* lib), standardised. A file #imported from one of them OUTSIDE the prelude
|* is recorded in `stdlibFiles` (absolute path -> its name within the dir):
|* the interface treats it as ambient, like the prelude, and lists the names
|* as `stdImports` for a client to import itself (bug 637).
\****************************************************************************/
/****************************************************************************\
|* `#goal speed` / `#goal accuracy`: the compilation unit's default goal for
|* its loops and par blocks (0 none, 1 speed, 2 accuracy). A `:goal(…)` in the
|* code overrides it; it overrides the driver's -fgoal=. The directive is
|* consumed, like #define.
\****************************************************************************/
@property(nonatomic, readonly) NSUInteger goalDirective;
/****************************************************************************\
|* Every file of the standard library and the prelude this unit imported, in
|* both spellings: the standardised absolute path and the path as the #line
|* directives (and so the tokens) name it. --par-style=auto leaves loops in these
|* files alone: the runtime's own loops wrapped in blocks re-entered it.
\****************************************************************************/
@property(nonatomic, readonly) NSSet<NSString*>* libraryFiles;

@property(nonatomic, copy) NSArray<NSString*>* stdlibDirs;
// Searched first, and only, by standard-library files' imports (#1794).
@property(nonatomic, copy) NSArray<NSString*>* stdlibOnlyPaths;
@property(nonatomic, readonly) NSDictionary<NSString*, NSString*>* stdlibFiles;
/****************************************************************************\
|* libRuntime (owner, 2026-11-03). Building it: the standard-library files it
|* is made of (Runtime.list's names), the module's own — exported, neither
|* ambient nor stdImports. A program: what the target's prebuilt libRuntime
|* provides; at the first #import of one of those files the library is
|* imported instead (once), and every file it provides is skipped. As the port.
\****************************************************************************/
@property(nonatomic, copy, nullable) NSSet<NSString*>* runtimeMembers;
@property(nonatomic, copy, nullable) NSSet<NSString*>* runtimeOffer;
// Building an xc library (#1695): every standard-library file it reaches but
// those it takes from an imported library is a member, as libRuntime's are,
// except the ones +keepAsSource names.
@property(nonatomic) BOOL runtimeAllStd;
+ (BOOL)keepAsSource:(NSString*)name;
// The standard-library files a library provides that this unit had read as
// source before it named the library (#1695), and those to skip from the start
// on the pass that follows. As the port.
@property(nonatomic, readonly) NSArray<NSString*>* lateProvided;
- (void)preProvide:(NSArray<NSString*>*)names;
// …and those an imported library carries as source that this library had
// taken as its own before it named that library, and those to leave as source
// from the start on the pass that follows.
@property(nonatomic, readonly) NSArray<NSString*>* lateCarried;
- (void)preCarry:(NSArray<NSString*>*)names;
// The standard-library files the unit takes from a library's copy (#1762):
// library file name -> the files, whose #defines come with that library's.
- (void)setTakenStd:(NSDictionary<NSString*, NSArray<NSString*>*>*)taken;
// The members this unit took in, sorted: the interface's `provides`.
- (NSArray<NSString*>*)providedFiles;
// The standard-library files a library provides that this unit imports,
// directly or through one of them (#1674). As the port's requestedProvided.
@property(nonatomic, readonly) NSSet<NSString*>* requestedProvided;
// A library being built: each spelling of one of its own standard-library
// files -> its name (#1674).
@property(nonatomic, readonly) NSDictionary<NSString*, NSString*>* runtimeFileNames;
// What a library provides (its interface's `provides`), empty for any other.
- (NSArray<NSString*>*)providesOfLibrary:(NSString*)path;
// The macros this unit's own files define, as `#define` text, sorted: a
// library's interface carries them (`defines`).
- (NSArray<NSString*>*)ownDefines;
- (NSArray<NSArray<NSString*>*>*)definesWithFiles;

/****************************************************************************\
|* Resolved `.so` paths gathered from library-metadata `#import`s, in first-
|* seen order and de-duplicated (`#import` is include-once). The driver
|* consumes these after preprocessing to synthesise typed declarations.
\****************************************************************************/
@property(nonatomic, readonly) NSArray<NSString*>* metadataImports;
/// The files that imported library `path`, or nil (#786).
- (nullable NSArray<NSString*>*)importersOf:(NSString*)path;

- (instancetype)initWithDiagnostics:(nullable XTDiagnosticEngine*)diagnostics NS_DESIGNATED_INITIALIZER;

/****************************************************************************\
|* Pre-define a macro from the command line (equivalent to -D name[=value]).
\****************************************************************************/
- (void)defineMacro:(NSString*)name value:(nullable NSString*)value;

/****************************************************************************\
|* Preprocess a source file and return the expanded text.
|* Returns nil and emits diagnostics on fatal error.
\****************************************************************************/
- (nullable NSString*)preprocessFile:(NSString*)path error:(NSError**)outError;

/****************************************************************************\
|* Preprocess source text (already loaded) with the given filename for diagnostics.
\****************************************************************************/
- (NSString*)preprocessSource:(NSString*)source filename:(NSString*)filename;

@end

NS_ASSUME_NONNULL_END
