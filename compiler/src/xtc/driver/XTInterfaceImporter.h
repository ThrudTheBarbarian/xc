#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class XTASTNode;
@class XTTypeTable;

// Reads the `.xtc.iface` section that --emit-lib embedded in a binary xtc library
// (the inverse of XTInterfaceSerializer) and reconstructs its public declarations.
// This is the xtc-module sibling of XTDwarfReader (which imports C libraries): an
// app that `#import <XTGem>`s a .so gets its classes/protocols/enums back without
// the source, so it type-checks and dispatches against them; the bodies live in
// the .so (B1: binary xtc modules).
@interface XTInterfaceImporter : NSObject

// The `.xtc.iface` JSON embedded in the ELF `.so` at `path`, or nil if the file
// carries no such section (⇒ it's a C library, not an xtc module).
// An interface's parsed root, kept by its text (a unit reads one a dozen times).
+ (nullable id)rootFromJSON:(nullable NSString*)json;
+ (nullable NSString*)interfaceJSONFromLibrary:(NSString*)path;

// Reconstruct the declarations described by `json`: register class/protocol/enum
// type markers in `tt` (so the importing source names them) and return the rebuilt
// declaration nodes to prepend to the program. Class method bodies are nil — they
// are external symbols (Class$method) the linker resolves against the .so.
/****************************************************************************\
|* The vtable slot indices a library committed to: @{ @"protocolSlots": …,
|* @"methodSlots": … }. The client must ADOPT these — its own numbering would
|* disagree, and the library's vtables are already emitted.
\****************************************************************************/
+ (NSDictionary*)slotsFromJSON:(NSString*)json;
// The standard-library files a library provides that the unit imports: an
// interface read after shows their declarations alone of those files' (#1674).
+ (void)setRequestedStdFiles:(nullable NSSet<NSString*>*)files;
// A plugin host (#1853): adopts the slots of libRuntime's classes for plugin
// hosts and their plugins; any other unit numbers its own copies' slots.
+ (void)setPluginUnit:(BOOL)b;
// A library this pass imports keeps declarations of standard-library file
// `file` to itself (#1823).
+ (BOOL)hidesStdFile:(NSString*)file;

/****************************************************************************\
|* The C libraries an imported xtc library depends on for its types (`#import
|* <GEM>`), so the client can re-import the SAME .so and resolve them from the one
|* source of truth. A reference, not a copy.
\****************************************************************************/
+ (NSArray<NSString*>*)cImportsFromJSON:(NSString*)json;

/****************************************************************************\
|* The module's class table function (`_xtc_cnew_<hash>`), which a client's own
|* table calls so `Object.newInstanceOfClass` finds this module's classes. nil
|* for an interface written before class tables existed.
\****************************************************************************/
+ (nullable NSString*)classTableFromJSON:(NSString*)json;
// A library's class-layout id (#1572), or nil: built before there was one.
+ (nullable NSString*)abiFromJSON:(NSString*)json;
// The symbols of the functions and methods a library's interface says are
// pure (#1589: `"effects": "pure"`), from the records this unit sees. An
// interface without one (an older library) says nothing, and a call to it
// keeps a par block serial, as before. As the port's IfaceImport.pureSyms.
+ (NSArray<NSString*>*)pureSymbolsFromJSON:(NSString*)json;
// Its own-index writers (#1774: `"writes": [[p, k], ...]`), symbol -> the
// pairs (pointer argument, index argument), flat, from the records this unit
// sees. As the port's IfaceImport.ownIdx.
+ (NSDictionary<NSString*, NSArray<NSNumber*>*>*)ownIndexSymbolsFromJSON:(NSString*)json;
// The same by a free function's name, for the parse: the pairs, or an empty
// list for a name with none (or two functions of the name that disagree).
// `summarised` gains each name whose one function is pure or such a writer.
// As the port's IfaceImport.ownIdxNamed and summarisedNamed.
+ (NSDictionary<NSString*, NSArray<NSNumber*>*>*)ownIndexNamedFromJSON:(NSString*)json
                                                            summarised:(NSMutableSet<NSString*>*)summarised;

/// The names of the globals the module defines (its `globals` section). They
/// are not imported as declarations; a client's own `extern` of one resolves
/// in the module's wasm package (#648).
+ (NSSet<NSString*>*)globalNamesFromJSON:(NSString*)json;

/****************************************************************************\
|* Type names an imported interface NAMED but that could not be resolved. Drained
|* by the driver and turned into real, FATAL diagnostics — printing to stderr and
|* carrying on is how the compiler ends up emitting a program built on a type it
|* silently replaced with `void`.
\****************************************************************************/
+ (NSArray<NSString*>*)drainUnresolvedTypeNames;

+ (NSArray<XTASTNode*>*)declarationsFromJSON:(NSString*)json
                               intoTypeTable:(XTTypeTable*)tt;

// Records the declarations a library's interface keeps from this unit
// (#1674) with XTDiagnosticEngine, so an error naming one says which file to
// import. `library` is the library's file name.
+ (void)noteHiddenFromJSON:(NSString*)json library:(NSString*)library;

/// The load-time check symbol of a public global (#1635): named with a
/// FNV-1a hash of its type as the interface spells it. As the port's
/// globalAbiSymbol.
+ (NSString*)globalAbiSymbol:(NSString*)name type:(nullable NSString*)type;

/// A library's public globals and the type its interface gives each, where
/// it exports every one it lists (#1635); empty otherwise.
+ (NSDictionary<NSString*, NSString*>*)globalTypesFromJSON:(NSString*)json;

/// The load-time check of each class a library exports (#1784): name ->
/// `__xcc_class_layout_<name>_<hash>`, the FNV-1a 64-bit hash of the class's
/// layout as its interface record gives it. As the port's classLayoutSymbols.
+ (NSDictionary<NSString*, NSString*>*)classLayoutSymbolsFromRoot:(nullable NSDictionary*)root;
/// libRuntime's: those and its interface's `bindable` classes' (#1782). As
/// the port's runtimeLayoutSymbols.
+ (NSDictionary<NSString*, NSString*>*)runtimeLayoutSymbolsFromRoot:(nullable NSDictionary*)root;
/// The checks for a list of class records. As the port's classLayoutSymbolsOf.
+ (NSDictionary<NSString*, NSString*>*)classLayoutSymbolsOf:(NSArray*)cs;

@end

NS_ASSUME_NONNULL_END
