//xtc-na: xt6502 — a compact-objects target's allocator has another header
// alloc_usable.xc — a block's usable size (#1957): Memory.usableSize, through
// the runtime's _xtc_alloc_usable, gives a heap block's size in bytes (its
// count times its element size) without reading the header, so code that
// grows a block itself (UXKit's realloc on wasm32) needs no allocator layout.
#import "Stdio.xc"
#import "Memory.xc"

struct Pair { u32 a; u32 b; }

i32 main(void)
    {
    u8* bytes = new u8[100];
    u32* words = new u32[7];
    u64* longs = new u64[3];
    Pair* pairs = new Pair[5];
    u8* none = new u8[0];
    u8* wide = new u8[70000];   // a count past 16 bits (m68k keeps it whole elsewhere)
    Stdio.printf("u8[100] %lu\n", Memory.usableSize((pointer)bytes));
    Stdio.printf("u32[7] %lu\n", Memory.usableSize((pointer)words));
    Stdio.printf("u64[3] %lu\n", Memory.usableSize((pointer)longs));
    Stdio.printf("Pair[5] %lu\n", Memory.usableSize((pointer)pairs));
    Stdio.printf("u8[0] %lu\n", Memory.usableSize((pointer)none));
    Stdio.printf("u8[70000] %lu\n", Memory.usableSize((pointer)wide));
    Stdio.printf("null %lu\n", Memory.usableSize((pointer)0));
    // A block grown by hand, as a realloc does: the old bytes copied.
    for (u32 i = (u32)0; i < (u32)100; i++)
        bytes[i] = (u8)i;
    u64 n = Memory.usableSize((pointer)bytes);
    u8* bigger = new u8[200];
    for (u64 i = (u64)0; i < n; i++)
        bigger[i] = bytes[i];
    Stdio.printf("grown %lu, byte 99 is %u\n", Memory.usableSize((pointer)bigger), (u32)bigger[99]);
    return 0;
    }
