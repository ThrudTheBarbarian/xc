#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class XTProgramNode;
@class XTClassDeclNode;
@class XTProtocolDeclNode;

// Serialises a compiled module's PUBLIC declarations (classes, protocols, enums)
// into a JSON "module interface" — the payload embedded in a binary library's
// `.xtc.iface` ELF section under --emit-lib. An app that `#import <Lib>`s the .so
// reads this back to reconstruct the declarations (B1: binary xtc modules), so it
// can type-check and dispatch against the library without its source.
//
// Only declarations are captured (no statement bodies): the importing compiler
// re-lowers them with the same algorithm, so ivar offsets, vtable slots and the
// `Class$method` symbol mangling are recomputed identically — the bodies live in
// the .so, referenced by those deterministic names.
// The class-layout id of the library being built (#1572), written into its
// interface as "abi"; set by the driver for --emit-lib, nil otherwise.
extern NSString * _Nullable XTInterfaceAbiId;

@interface XTInterfaceSerializer : NSObject
+ (nullable NSString*)jsonForProgram:(XTProgramNode*)program;

// The library's functions the lowering found pure (#1589), by symbol: the
// interface writes `"effects": "pure"` on each free function and static
// method among them (nil: none, every interface as before). Resets the list
// pureWritten returns.
+ (void)setPure:(nullable NSSet<NSString*>*)pure;
// The symbols the last interface wrote as pure, class methods first (in
// declaration order), then free functions, as the port writes them: the
// library defines a marker for each, which a client that relied on it
// refers to.
+ (NSArray<NSString*>*)pureWritten;
// The library's own-index writers (#1774), by symbol, each with its pairs
// (pointer argument, index argument), flat: the interface writes
// `"writes": [[p, k], ...]` on each free function and static method among
// them that is not pure, throws, variadic or returns by value (nil: none).
// Resets the list ownIdxWritten returns.
+ (void)setOwnIdx:(nullable NSDictionary<NSString*, NSArray<NSNumber*>*>*)ownIdx;
// The symbols the last interface wrote with "writes", methods first, then
// free functions, as the port writes them: the library defines a marker for
// each, which a client that relied on it refers to.
+ (NSArray<NSString*>*)ownIdxWritten;

/****************************************************************************\
|* As above, but also records the VTABLE SLOT indices this build committed to.
|*
|* Slots are numbered per compilation unit, and a library's set of methods is not
|* the client's — so without this the client renumbers from 0 and dispatches
|* through a `Proto@` receiver into the wrong slot. The library's numbering has to
|* travel with it. `protocolSlots` is protocol → (method → slot); `methodSlots` is
|* label → slot.
\****************************************************************************/
+ (nullable NSString*)jsonForProgram:(XTProgramNode*)program
                       protocolSlots:(nullable NSDictionary*)protocolSlots
                         methodSlots:(nullable NSDictionary*)methodSlots;

/****************************************************************************\
|* As above, plus `cImports` — the C libraries this one `#import`ed, recorded as
|* a REFERENCE rather than a copy.
|*
|* A binding library's whole point is to expose a C library's types (Xtg's claim
|* is literally "a view IS a GEM object", so XGViewTree.objects() returns
|* OBJECT@). Those types come from libGEM's DWARF, not from this library's source,
|* so it cannot describe them — and it must not TRY: re-serialising OBJECT would
|* let two libraries silently disagree about its layout after an aes.h change, and
|* a layout disagreement across a .so is the worst failure this project has —
|* nothing type-checks it and nothing reports it.
|*
|* So record only WHERE the type lives. The client re-imports the same libGEM.so
|* through the same DWARF reader, and there is exactly one source of truth.
\****************************************************************************/
+ (nullable NSString*)jsonForProgram:(XTProgramNode*)program
                       protocolSlots:(nullable NSDictionary*)protocolSlots
                         methodSlots:(nullable NSDictionary*)methodSlots
                            cImports:(nullable NSArray<NSString*>*)cImports;

/****************************************************************************|* As above, excluding declarations whose source file is in `excludeFiles`
|* (standardized absolute paths — the driver's preludeFiles). The ambient
|* platform surface is every unit's; a module's interface must not re-export
|* it, or a consumer's own prelude collides with the metadata (task #36).
\****************************************************************************/
+ (nullable NSString*)jsonForProgram:(XTProgramNode*)program
                       protocolSlots:(nullable NSDictionary*)protocolSlots
                         methodSlots:(nullable NSDictionary*)methodSlots
                            cImports:(nullable NSArray<NSString*>*)cImports
                        excludeFiles:(nullable NSSet<NSString*>*)excludeFiles;

/****************************************************************************\
|* As above, also naming the module's class table function (`classTable`), so
|* a client's `Object.newInstanceOfClass` can reach this module's classes. The
|* key is written only when there is a table.
\****************************************************************************/
+ (nullable NSString*)jsonForProgram:(XTProgramNode*)program
                       protocolSlots:(nullable NSDictionary*)protocolSlots
                         methodSlots:(nullable NSDictionary*)methodSlots
                            cImports:(nullable NSArray<NSString*>*)cImports
                        excludeFiles:(nullable NSSet<NSString*>*)excludeFiles
                          classTable:(nullable NSString*)classTable;
/****************************************************************************\
|* As above, also leaving out the standard library the unit imported outside
|* the prelude (`stdlibFiles`, absolute path -> name in its directory) and
|* naming those files under `stdImports` for a client to import (bug 637).
\****************************************************************************/
+ (nullable NSString*)jsonForProgram:(XTProgramNode*)program
                       protocolSlots:(nullable NSDictionary*)protocolSlots
                         methodSlots:(nullable NSDictionary*)methodSlots
                            cImports:(nullable NSArray<NSString*>*)cImports
                        excludeFiles:(nullable NSSet<NSString*>*)excludeFiles
                          classTable:(nullable NSString*)classTable
                         stdlibFiles:(nullable NSDictionary<NSString*, NSString*>*)stdlibFiles;
// libRuntime's interface: `provides` (the standard-library files it is made
// of, sorted) added to an interface already written, canonical again. As the
// port's IfaceWrite.withProvides.
+ (NSString*)json:(NSString*)json withProvides:(NSArray<NSString*>*)names;
// libRuntime's files for plugin hosts and their plugins (#1853): left out of
// `stdImports` while set, and written with their classes and hash.
+ (void)setSharedStdNames:(nullable NSSet<NSString*>*)names;
+ (NSString*)json:(NSString*)json withPluginShared:(NSArray<NSString*>*)names state:(NSString*)state
          classes:(NSArray<NSString*>*)classes;
// An xc library's interface: its bindable standard-library files' classes
// (#1762). As the port's IfaceWrite.withBindable.
+ (NSString*)json:(NSString*)json withBindable:(NSSet<NSString*>*)files program:(XTProgramNode *)program;
// …and all each of those files declares, with its #defines (`bindableDecls`,
// #1762). As the port's IfaceWrite.withBindableDecls.
+ (NSString*)json:(NSString*)json withBindableDecls:(NSDictionary<NSString*, NSSet<NSString*>*>*)files
          program:(XTProgramNode*)program protocolSlots:(nullable NSDictionary*)protocolSlots
      methodSlots:(nullable NSDictionary*)methodSlots cImports:(nullable NSArray<NSString*>*)cImports
          defines:(NSDictionary<NSString*, NSArray<NSString*>*>*)defines;
// A class's and a protocol's interface records, as `classes`, `protocols` and
// `bindable` write them, and a JSON value written canonically: what a client
// compares with a library's `bindable` (#1762).
+ (NSDictionary*)dictForClass:(XTClassDeclNode*)c;
+ (NSDictionary*)dictForProtocol:(XTProtocolDeclNode*)p;
+ (NSString*)canonicalJSON:(id)value;
// …and which of an xc library's declarations its provided standard-library
// files made (`stdDecls`, name -> file), kept to those it declares (#1674).
+ (NSString*)json:(NSString*)json withStdDecls:(NSDictionary<NSString*, NSString*>*)candidates;
// A library built of xc alone (#15): `"pure": true` added to an interface
// already written. As the port's IfaceWrite.withPure.
+ (NSString*)jsonWithPure:(NSString*)json;
// A library built with --par-devices=cpu (#1995): `"parDevices": "cpu"`.
+ (NSString*)jsonWithParCpu:(NSString*)json;
// …and a library's standard-library state hash, written as `stdState`, and
// each of its files' own hash, by name, written as `stdHashes`.
+ (nullable NSString*)jsonForProgram:(XTProgramNode*)program
                       protocolSlots:(nullable NSDictionary*)protocolSlots
                         methodSlots:(nullable NSDictionary*)methodSlots
                            cImports:(nullable NSArray<NSString*>*)cImports
                        excludeFiles:(nullable NSSet<NSString*>*)excludeFiles
                          classTable:(nullable NSString*)classTable
                         stdlibFiles:(nullable NSDictionary<NSString*, NSString*>*)stdlibFiles
                            stdState:(nullable NSString*)stdState
                           stdHashes:(nullable NSDictionary<NSString*, NSString*>*)stdHashes
                             defines:(nullable NSArray<NSString*>*)defines;
@end

@class XTASTNode;
@class XTVariableDeclNode;

// What a library exports of its globals (#1635).
@interface XTInterfaceSerializer (PublicGlobals)
/// Whether a declaration is ambient: the prelude's, the standard library's
/// or the compiler's own, so not this module's to export.
+ (BOOL)isAmbient:(XTASTNode *)d
     excludeFiles:(nullable NSSet<NSString *> *)excludeFiles
      stdlibFiles:(nullable NSDictionary<NSString *, NSString *> *)stdlibFiles;

/// The public globals a library exports and its interface records (#1635).
+ (NSSet<NSString *> *)publicGlobalNamesIn:(XTProgramNode *)program
                              excludeFiles:(nullable NSSet<NSString *> *)excludeFiles
                               stdlibFiles:(nullable NSDictionary<NSString *, NSString *> *)stdlibFiles;

/// A global's type as the interface spells it (an unsized array sized).
+ (NSString *)globalTypeSpelling:(XTVariableDeclNode *)v;
@end

NS_ASSUME_NONNULL_END
