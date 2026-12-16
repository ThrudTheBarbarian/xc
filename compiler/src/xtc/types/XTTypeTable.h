#import <Foundation/Foundation.h>
#import "XTType.h"

NS_ASSUME_NONNULL_BEGIN

/****************************************************************************\
|* Global registry mapping type names → XTType.
|* Handles typedef resolution, struct/enum/class registration.
\****************************************************************************/
@interface XTTypeTable : NSObject

/****************************************************************************\
|* Initialise the type table with all built-in scalar types pre-registered.
|* @return A new type table.
\****************************************************************************/
- (instancetype)init NS_DESIGNATED_INITIALIZER;

/****************************************************************************\
|* Registers a named type (struct, enum, class, typedef alias).
\****************************************************************************/
- (void)registerType:(XTType*)type forName:(NSString*)name;

/****************************************************************************\
|* Returns a type by name, or nil if not found.
\****************************************************************************/
- (nullable XTType*)typeForName:(NSString*)name;

/****************************************************************************\
|* Returns YES if the name refers to a known type.
\****************************************************************************/
- (BOOL)isTypeName:(NSString*)name;

/****************************************************************************\
|* Pre-populated scalar type lookup by token type name.
\****************************************************************************/
- (nullable XTType*)scalarTypeForKeyword:(NSString*)keyword;

/// Every registered struct type, in no particular order. Used to SETTLE field
/// offsets once all declarations are in (see XTSemanticAnalyzer+Analysis).
- (NSArray*)allStructTypes;

/// The block signatures an imported interface carries (#1622): the base
/// class's mangled name (`Blk$void$K$P`) -> @[return XTType, the parameter
/// XTParamNodes]. The parser starts its own per-signature bases from these, so
/// a client makes each base class just as if it had spelled the signature.
@property(nonatomic, readonly) NSMutableDictionary<NSString*, NSArray*>* importedBlockBases;
/// An imported free function that returns a block -> that block type, so the
/// parse binds `auto b = f();` as a block (#1622).
@property(nonatomic, readonly) NSMutableDictionary<NSString*, XTType*>* importedBlockFnRets;

@end

NS_ASSUME_NONNULL_END
