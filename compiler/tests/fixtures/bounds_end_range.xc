//xtc-flags: -fbounds-check=light
// Under -fbounds-check, forming the address one past an array's last element
// is allowed (#1999): it is the usual end pointer and an empty range's start,
// and nothing is read through it. `String.withBytes(h + a, b - a)` with
// a == b == the length stopped the program. A heap array and a fixed one;
// the walk's last step forms the end pointer too. Reading through such an
// address still traps (tests/driver/bounds-end.sh).
#import "Foundation.xc"

u8 g[8];

i32 main(void)
    {
    u8* h = new u8[10];
    for (u32 i in 0..10)
        h[i] = (u8)97 + (u8)i;
    for (u32 i in 0..8)
        g[i] = (u8)65 + (u8)i;
    u32 a = (u32)10;
    u32 b = (u32)10;
    String* empty = String.withBytes(h + a, b - a);
    String* tail = String.withBytes(h + (u32)7, (u32)3);
    Stdio.printf("empty [%s] tail [%s]\n", empty.cString(), tail.cString());
    u8* end = &h[10];
    u32 n = (u32)0;
    for (u8* p = h; p != end; p = p + 1)
        n = n + (u32)1;
    u8* gend = &g[8];
    u32 m = (u32)0;
    for (u8* q = &g[0]; q != gend; q = q + 1)
        m = m + (u32)1;
    String* gempty = String.withBytes(&g[8], (u32)0);
    Stdio.printf("walked %u and %u, global empty [%s]\n", n, m, gempty.cString());
    return 0;
    }
