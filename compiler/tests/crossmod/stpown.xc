// stpown.xc — a client of libStpLib with a class of its own named Sha512
// (std-private.sh, #1674). The library's Sha512 is not in its scope, so this
// one is not a redefinition, and each side calls its own.
#import "Stdio.xc"
#import <StpLib>
class Sha512
    {
    static u32 into(u32 x) { return x * (u32)3; }
    }
i32 main(void)
    {
    Stdio.printf("own %u, library %u\n", Sha512.into((u32)7), StpLib.first((u32)100));
    return 0;
    }
