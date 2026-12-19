// stplib.xc — a library that uses a standard-library class privately
// (std-private.sh, #1674): Sha512, behind a function that returns a plain
// value. Its interface names no Sha512, so a client does not see the class.
#import "Sha512.xc"
class StpLib
    {
    // The first byte of the SHA-512 digest of n bytes of a fixed pattern.
    static u32 first(u32 n)
        {
        u8* buf = new u8[n];
        for (u32 i = (u32)0; i < n; i++)
            buf[i] = (u8)((i * (u32)7) % (u32)13);
        u8* out = new u8[64];
        Sha512.into(out, buf, n);
        return (u32)out[0];
        }
    }
