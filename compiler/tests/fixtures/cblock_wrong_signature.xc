//xtc-flags: target=arm64, expect=sema-error
// cblock_wrong_signature.xc — the block passed must have the declared signature;
// a block of another one is a type error, not a call with garbage arguments.
#import "Foundation.xc"
#import "CBlock.xc"
void dispatch_async(pointer q, cblock work void(void));
i32 main(void)
    {
    dispatch_async((pointer)0, block void(i32 n) { Stdio.printf("%ld\n", n); });
    return (i32)0;
    }
