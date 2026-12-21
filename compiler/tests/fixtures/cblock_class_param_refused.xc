//xtc-flags: target=arm64, expect=sema-error
// cblock_class_param_refused.xc — a C block's signature carries only what C passes:
// scalars, bool and pointers. A class pointer is refused.
#import "Foundation.xc"
#import "CBlock.xc"
void take(cblock work void(String* s));
i32 main(void) { return (i32)0; }
