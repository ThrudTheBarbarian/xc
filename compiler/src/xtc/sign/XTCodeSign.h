//
//  XTCodeSign.h — turn an (ad-hoc) Mach-O into a developer-signed one.
//
//  The last stage. Given a finished Mach-O and an identity (leaf cert + chain +
//  RSA key), it rebuilds the embedded signature SuperBlob — a full
//  CodeDirectory (SHA-256 page hashes + optional entitlement/requirement
//  special slots) plus the CMS SignedData over it — and re-splices it into the
//  file: the code never moves, only the __LINKEDIT trailer grows. No Apple APIs.
//
//  Gate: the output validates under `codesign -v`.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface XTCodeSign : NSObject

// Re-sign `machO`. `identifier` is the signing identifier (bundle id / binary
// name). `leafCertDer`/`chainDer`/`modulus`/`privateExponent` are the identity.
// `entitlementsXml` is the entitlements plist bytes to embed (slots 5 + 7), or
// nil for none. `signingTime` is a fixed "YYYYMMDDhhmmssZ". Returns the signed
// Mach-O, or nil (with *error set) on a shape it cannot handle. With no
// identity (leafCertDer nil) the signature is ad hoc: CodeDirectory flag
// CS_ADHOC, no team, an empty CMS blob; it still binds the Info.plist and
// CodeResources when they are given.
+ (nullable NSData*)resign:(NSData*)machO
                identifier:(NSString*)identifier
               leafCertDer:(nullable NSData*)leafCertDer
                  chainDer:(nullable NSArray<NSData*>*)chainDer
                   modulus:(nullable NSData*)modulus
           privateExponent:(nullable NSData*)privateExponent
           entitlementsXml:(nullable NSData*)entitlementsXml
                 infoPlist:(nullable NSData*)infoPlist
             codeResources:(nullable NSData*)codeResources
               signingTime:(NSString*)signingTime
                     error:(NSString* _Nullable* _Nullable)error;

// A signed Mach-O's code directory hash: the first 20 bytes of the SHA-256 of
// its CodeDirectory blob, or nil if it has none.
+ (nullable NSData*)cdhashOfMachO:(NSData*)machO;

@end

NS_ASSUME_NONNULL_END
