// stppubown.xc — a client of libStpPub with a class of its own named Sort
// (std-private.sh, #1674): refused, since the library's API names Sort.
#import <StpPub>
class Sort
    {
    static u32 into(u32 x) { return x * (u32)3; }
    }
i32 main(void)
    {
    return (i32)Sort.into((u32)1);
    }
