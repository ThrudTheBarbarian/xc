//xtc-flags: target=arm64, expect=sema-error
// cblock_body_refused.xc — a cblock parameter is for a C function (c-blocks.md):
// a function with a body takes an ordinary block instead.
#import "Foundation.xc"
#import "CBlock.xc"
void run(cblock work void(void)) { }
i32 main(void) { return (i32)0; }
