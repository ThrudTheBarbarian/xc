// stppubown.xc — a client of libStpPub with a class of its own named Sha512
// (std-private.sh, #1674): refused, since the library's API names Sha512.
#import <StpPub>
class Sha512
    {
    static u32 into(u32 x) { return x * (u32)3; }
    }
i32 main(void)
    {
    return (i32)Sha512.into((u32)1);
    }
