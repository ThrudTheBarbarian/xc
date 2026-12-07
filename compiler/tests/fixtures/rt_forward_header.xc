//xtc-na: xt6502 — its forward headers come with its runtime (#636)
// rt_forward_header.xc — the runtime's forward headers (#636, stage 1): an
// instance held inside another, or an element of an array of instances, has
// an 8-byte header that forwards to its owner, and retaining or releasing it
// retains or releases the outermost owner. The compiler does not lay such
// headers out yet, so this one writes them by hand into a block's spare
// bytes and drives the runtime's entry points directly:
//   T1  a header forwarding to its block: retain and release move the
//       block's own count
//   T2  a chain (inner -> middle -> block): the outermost owner's count moves
//   T3  the last release through an inner header frees the owner (its
//       dealloc runs once)
//   T4  a weak pointer to an inner instance is zeroed when the owner goes
//   T5  the compiler's own inline retain and release on a strong local that
//       holds an inner instance count the owner (stage 2)
#import "Stdio.xc"

void _xtc_fwd_init(pointer p, pointer owner);
void _xtc_fwd_init_n(pointer first, u64 count, u64 stride, pointer owner);
void _xtc_retain_fwd(pointer p);
void _xtc_release_fwd(pointer p);

u32 freed = 0;

class Box : Object
    {
    u64 pad[16];
    void dealloc(void) { freed = freed + (u32)1; }
    }

// The owner's count: 32 bits at -4, or 16 at -2 on arm9 and m68k.
#if ARCH_armv7 || ARCH_m68k
u32 countOf(pointer o) { return (u32)*(u16*)((u64)o - (u64)2); }
#else
u32 countOf(pointer o) { return *(u32*)((u64)o - (u64)4); }
#endif

i32 main(void)
    {
    // T1: inner at byte 24 of the box's ivars, forwarding to the box.
    Box* b = new Box();
    pointer base = (pointer)b;
    pointer inner = (pointer)((u64)base + (u64)32);
    _xtc_fwd_init(inner, base);
    Stdio.printf("T1 %u", countOf(base));
    _xtc_retain_fwd(inner);
    Stdio.printf(" %u", countOf(base));
    _xtc_release_fwd(inner);
    Stdio.printf(" %u\n", countOf(base));

    // T2: middle at 64 forwards to the box, deep at 96 forwards to middle.
    pointer middle = (pointer)((u64)base + (u64)64);
    pointer deep = (pointer)((u64)base + (u64)96);
    _xtc_fwd_init(middle, base);
    _xtc_fwd_init(deep, middle);
    _xtc_retain_fwd(deep);
    _xtc_retain_fwd(deep);
    Stdio.printf("T2 %u", countOf(base));
    _xtc_release_fwd(deep);
    _xtc_release_fwd(deep);
    Stdio.printf(" %u\n", countOf(base));

    // An array of four 16-byte "elements" (8-byte header + 8 bytes) in a block.
    u8* arr = new u8[80];
    _xtc_fwd_init_n((pointer)((u64)arr + (u64)8), (u64)4, (u64)16, (pointer)arr);
    _xtc_retain_fwd((pointer)((u64)arr + (u64)56));
    Stdio.printf("T2 array %u", countOf((pointer)arr));
    _xtc_release_fwd((pointer)((u64)arr + (u64)56));
    Stdio.printf(" %u\n", countOf((pointer)arr));

    // T5: a strong local holding the inner instance: its inline retain
    // raises the box's count, and its release at the end of the scope
    // brings it back.
        {
        Box* q = (Box*)deep;
        Stdio.printf("T5 %u %u", countOf(base), q != nil ? (u32)1 : (u32)0);
        }
    Stdio.printf(" %u\n", countOf(base));

    // T4 (set up here): a weak slot naming deep; T3: hand the box's only
    // reference to deep, drop b's own, then release through deep.
    weak:Box* w = (Box*)deep;
    _xtc_retain_fwd(deep);
    b = nil;
    Stdio.printf("T3 alive %u freed %u\n", countOf(base), freed);
    _xtc_release_fwd(deep);
    Stdio.printf("T3 freed %u\n", freed);
    Stdio.printf("T4 %u\n", w == nil ? (u32)1 : (u32)0);
    return 0;
    }
