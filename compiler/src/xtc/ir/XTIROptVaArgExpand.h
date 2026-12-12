#import <Foundation/Foundation.h>
#import "XTIROptPass.h"

NS_ASSUME_NONNULL_BEGIN

// Lowering for the abstract VaStart / VaArg ops of an xc variadic: the cursor
// starts at the caller's pack area (the function's pack-pointer parameter) and
// each VaArg reads its slot there and advances (#1315). A C-convention variadic
// is left to a back end with a native va_list (arm64, arm9). Runs at every -O
// level (the ops MUST be gone before the backend).
@class XTIROptTargetProfile;

@interface XTIROptVaArgExpand : NSObject <XTIROptPass>
// The target profile: the int width a narrow argument was promoted to.
@property(nonatomic, strong, nullable) XTIROptTargetProfile* profile;
@end

NS_ASSUME_NONNULL_END
