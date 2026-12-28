// stplib.xc — a library that uses a standard-library class privately
// (std-private.sh, #1674): Sort, behind a function that returns a plain
// value. Its interface names no Sort, so a client does not see the class.
#import "Sort.xc"
i16 stpAscending(u16 a, u16 b) { return (i16)((i32)a - (i32)b); }
class StpLib
    {
    // The smallest of n values of a fixed pattern, found by sorting them.
    static u32 first(u32 n)
        {
        u16* buf = new u16[n];
        for (u32 i = (u32)0; i < n; i++)
            buf[i] = (u16)((i * (u32)7) % (u32)13 + (u32)1);
        Sort.qsort(buf, (u16)n, &stpAscending);
        return (u32)buf[0];
        }
    }
