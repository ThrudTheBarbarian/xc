// XTIROptInline.h — function inliner (IR optimisation pass)
//
// Inlines small single-basic-block leaf-ish callees into their call sites.
// The motivating case is the thin library wrappers on the hot path
// (Math.sqrt → Math$sqrt__f → __xm_sqrtf, Math.rand → Math$rand →
// Math$step): collapsing a call level removes per-call prologue/epilogue +
// arg-marshalling and lets the register allocator / CSE work across the
// former call boundary. Runs at -O2+.
#import <Foundation/Foundation.h>
#import "XTIROptPass.h"

@class XTIROptTargetProfile;

NS_ASSUME_NONNULL_BEGIN

@interface XTIROptInline : NSObject <XTIROptPass>
@property(nonatomic, strong, nullable) XTIROptTargetProfile* profile;
// Only the subscript checks (Checked.xc's _xt_check_*), after bounds-elide;
// every other run leaves them alone.
@property(nonatomic) BOOL checksOnly;
// A tensor block's kernel module (XTIRParCheck): the float bit casts the GPU
// printers know by name (`_xt_fpk_bits` and the rest) stay calls, so a
// FloatPack routine the kernel calls keeps them.
@property(nonatomic) BOOL keepBitCasts;
@end

NS_ASSUME_NONNULL_END
