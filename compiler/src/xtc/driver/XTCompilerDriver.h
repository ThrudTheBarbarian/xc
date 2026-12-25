#import <Foundation/Foundation.h>
#import "XTCommandLineOptions.h"
#import "XTDiagnosticEngine.h"

@class XTIRModule;

NS_ASSUME_NONNULL_BEGIN

@class XTProgramNode;
@class XTToken;
@class XTTypeTable;

@interface XTCompilerDriver : NSObject

@property (nonatomic, readonly) XTCommandLineOptions *options;
@property (nonatomic, readonly) XTDiagnosticEngine *diagnostics;

/****************************************************************************\
|* Shared-library `.so` paths whose symbols the just-compiled source
|* actually references (via `#import <lib>`). The dispatcher links against
|* these so the ELF records DT_NEEDED (from each .so's DT_SONAME) and the
|* loader resolves the imports. Populated by compileFrontendForFile:; empty
|* when nothing was imported. xtc-fe writes it to a `<output>.needs` sidecar
|* for the dispatcher to consume across the process boundary.
\****************************************************************************/
@property (nonatomic, readonly) NSArray<NSString *> *neededLibraryPaths;

/****************************************************************************\
|* The analysed program (post-sema AST). Exposed so xtc-fe can serialise the
|* public declarations into a binary library's `.xtc.iface` section under
|* --emit-lib. Populated by compileFrontendForFile:.
\****************************************************************************/
@property (nonatomic, readonly, nullable) XTProgramNode *analyzedProgram;

// The implicit prelude's file set (see XTPreprocessor.preludeFiles) — the
// interface serializer excludes declarations that originate there.
@property (nonatomic, readonly, nullable) NSSet<NSString *> *preludeFiles;
// The standard-library files the unit imported outside the prelude, absolute
// path -> name within its directory (see XTPreprocessor.stdlibFiles, bug 637).
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *stdlibFiles;
// A library's `stdState` (its interface's key): a hash of the standard-library
// sources it was built with, the prelude's and its stdImports', names and
// bytes. A client built from the same sources shares the library's copy of
// their state (globals, class static data) instead of keeping its own, so a
// stdlib singleton is one per process. nil unless --emit-lib.
@property (nonatomic, readonly, nullable) NSString *stdStateHash;
// …and each of those files' own hash, by name (`stdHashes`), so a client built
// from other sources can name the files that differ. nil unless --emit-lib.
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *stdStateHashes;
// Building libRuntime: the files it carries for plugin hosts and their plugins
// (#1853; absolute path -> name), and a hash of them. As the port's
// sharedNames / sharedState.
@property (nonatomic, readonly, copy, nullable) NSDictionary<NSString *, NSString *> *sharedStdlibFiles;
@property (nonatomic, readonly, nullable) NSString *sharedStateHash;
// …and the file that first named each block type's base class, so the block
// types those files alone use are listed with them. As the port.
@property (nonatomic, readonly, copy, nullable) NSDictionary<NSString *, NSString *> *blockFirstFiles;
// The macros the unit's own files define (XTPreprocessor.ownDefines), which a
// library's interface carries as `defines`.
@property (nonatomic, readonly, nullable) NSArray<NSString *> *ownDefines;
// Every macro the unit defines with its file, as pairs (XTPreprocessor
// definesWithFiles): a library's `bindableDecls` takes each bindable file's
// from these (#1762).
@property (nonatomic, readonly, nullable) NSArray<NSArray<NSString *> *> *definesWithFiles;
// Building libRuntime: the runtime files the unit took in (its `provides`).
@property (nonatomic, readonly, nullable) NSArray<NSString *> *providedFiles;
// A library build: the standard-library files it compiles as its own copies,
// whose classes go in the interface's `bindable` (#1762). As the port.
@property (nonatomic, readonly, nullable) NSSet<NSString *> *bindableFiles;
// …and each spelling of one of an xc library's own standard-library files ->
// its name, by which its interface says where a declaration came from (#1674).
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *runtimeFileNames;
// The program or library is of xc alone, its imports included (#15): a
// library's interface then says `pure`.
@property (nonatomic, readonly) BOOL pureResolved;
/****************************************************************************\
|* The vtable slot indices this build committed to — serialised into the
|* library's interface under --emit-lib so a client adopts them rather than
|* renumbering from 0 (which dispatched through the wrong slot entirely).
\****************************************************************************/
@property (nonatomic, readonly, nullable) NSArray<NSString *> *cLibraryImports;
@property (nonatomic, readonly, nullable) NSDictionary *protocolSlots;
@property (nonatomic, readonly, nullable) NSDictionary *virtualMethodSlots;
/****************************************************************************\
|* The name of this module's class table function (`_xtc_cnew_<hash>`), which
|* `Object.newInstanceOfClass` reaches from a module that imports this one.
|* nil when the module emitted none. Serialised into the interface as
|* `classTable`.
\****************************************************************************/
@property (nonatomic, readonly, nullable) NSString *classTableSymbol;

/****************************************************************************\
|* Initialise the compiler driver with parsed command-line options.
|* @param options  The parsed command-line options.
|* @return  A configured compiler driver ready to compile.
\****************************************************************************/
- (instancetype)initWithOptions:(XTCommandLineOptions *)options NS_DESIGNATED_INITIALIZER;
// The runtime class-name tables (className / newInstanceOfClass), injected
// before sema. Exposed for the in-process corpus sweep, which parses and
// analyses without the driver's full pipeline.
- (XTProgramNode *)injectClassNames:(XTProgramNode *)ast
                        classNames:(BOOL)named
                        ifaceJsons:(NSArray<NSString *> *)ifaceJsons
                        ifacePaths:(NSArray<NSString *> *)ifacePaths
                         typeTable:(XTTypeTable *)tt
                             arm64:(BOOL)arm64
                        switchable:(nullable BOOL *)switchable;
// The runtime helper a `(P* ?)obj` downcast lowers to on the backends that carry
// the conformance list, injected before sema. Exposed for the same sweep.
- (XTProgramNode *)injectConformanceHelper:(XTProgramNode *)ast
                                 typeTable:(XTTypeTable *)tt
                                     arm64:(BOOL)arm64;

/****************************************************************************\
|* Run the IR frontend (preprocess → lex → parse → sema → IR-lower →
|* verify) on a single source file and return the resulting IR module.
|* Used by xtc-fe and the in-process backend pipeline both. Returns nil
|* on any frontend error (errors are printed via the diagnostic engine).
\****************************************************************************/
- (nullable XTIRModule *)compileFrontendForFile:(NSString *)inputFile;
/// The tensor class names (`__tensor_<T>_<R>`) a text holds, in order.
+ (NSArray<NSString *> *)tensorNamesInText:(NSString *)text;
/// The tensor kernels a pass has joined with those sema asks for, sorted;
/// nil when it asks for none it lacks.
+ (nullable NSArray<NSString *> *)tensorKernels:(nullable NSArray<NSString *> *)have with:(NSArray<NSString *> *)want;

/****************************************************************************\
|* Print the C interface this target auto-imports (the libc the driver finds
|* on the library search path) as xtc declarations, sorted by name.
|*
|* The self-hosted front end has no DWARF reader, so it reads the same
|* declarations out of a bundled stub — and the stub is GENERATED from this,
|* the way selfhost/lexer/TokenType.xc is generated from XTTokenType.h. A
|* hand-written stub would drift from the real libc silently.
\****************************************************************************/
- (int)dumpCInterfaceDeclarations;

@end

NS_ASSUME_NONNULL_END
