//xtc-flags: target=arm64
// An array of more than 65535 elements on m68k, whose header keeps a 16-bit
// count (#1582): the block is as large as the array, the header keeps the
// whole count, and `.length`, a u16 there, stops the program rather than
// report a wrapped value (it used to read 34464). Elsewhere the length is
// the array's.
#import "Stdio.xc"

u32 scaled(u32 k)
    {
    return k * (u32)1000;
    }

i32 main(void)
    {
    Stdio.printf("before\n");
    u8* a = new u8[scaled((u32)100)];
    a[99999] = (u8)7;
    Stdio.printf("%u\n", (u32)a[99999]);
    Stdio.printf("%u\n", (u32)a.length);
    return 0;
    }
