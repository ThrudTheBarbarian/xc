//xtc-flags: target=arm64, expect=sema-error
// cblock_needs_import.xc — the bridge lives in CBlock.xc; without it the
// declaration says so rather than failing later on a missing class.
#import "Foundation.xc"
void dispatch_async(pointer q, cblock work void(void));
i32 main(void) { return (i32)0; }
