// rt_forward_header.xc — forward headers (#636): an instance held inside
// another, or an element of an array of instances, has an 8-byte header that
// forwards to its owner, and retaining or releasing it retains or releases
// the outermost owner. The compiler does not lay such headers out yet, so
// this one writes them as the compiler will (fwdInit: the distance back to
// the owner, a u32 at -8, and the word 0xC000C000 at -4, which is 0xC000 in
// a target's 16-bit count too) into a block's spare bytes, and lets the
// compiler's own retains and releases (strong locals) count through them:
//   T1  a header forwarding to its block: a strong local holding it raises
//       the block's count, and its end brings it back
//   T2  a chain (inner -> middle -> block), and an array element
//   T3  the last release through an inner header frees the owner (its
//       dealloc runs once)
//   T4  a weak pointer to an inner instance is zeroed when the owner goes
//       (weak references do nothing on xt6502: its own expected output)
//   T6  the runtime's own entry points (_xtc_fwd_init, _xtc_retain_fwd,
//       _xtc_release_fwd), where the runtime has them
#import "Stdio.xc"

#if !ARCH_6502
void _xtc_fwd_init(pointer p, pointer owner);
void _xtc_retain_fwd(pointer p);
void _xtc_release_fwd(pointer p);
#endif

u32 freed = 0;

class Box : Object
    {
    u64 pad[16];
    void dealloc(void) { freed = freed + (u32)1; }
    }

// The header as the compiler writes it.
void fwdInit(u8* p, u8* owner)
    {
    *(u32*)(p - 8) = (u32)((u64)p - (u64)owner);
    *(u32*)(p - 4) = (u32)$C000C000;
    }

// The owner's count: 32 bits at -4, or 16 at -2 on arm9, m68k and xt6502.
u32 countOf(u8* o)
    {
#if ARCH_armv7 || ARCH_m68k || ARCH_6502
    return (u32)*(u16*)(o - 2);
#else
    return *(u32*)(o - 4);
#endif
    }

i32 main(void)
    {
    // T1: inner at byte 32 of the box's ivars, forwarding to the box.
    Box* b = new Box();
    u8* base = (u8*)b;
    u8* inner = base + 32;
    fwdInit(inner, base);
    Stdio.printf("T1 %u", countOf(base));
        {
        Box* q = (Box*)inner;
        Stdio.printf(" %u", countOf(base));
        }
    Stdio.printf(" %u\n", countOf(base));

    // T2: middle at 64 forwards to the box, deep at 96 forwards to middle.
    u8* middle = base + 64;
    u8* deep = base + 96;
    fwdInit(middle, base);
    fwdInit(deep, middle);
        {
        Box* q1 = (Box*)deep;
        Box* q2 = (Box*)deep;
        Stdio.printf("T2 %u", countOf(base));
        }
    Stdio.printf(" %u\n", countOf(base));

    // An array of four 16-byte "elements" (8-byte header + 8 bytes) in a block.
    u8* arr = new u8[80];
    for (u32 i in 0..4)
        fwdInit(arr + 8 + i * (u32)16, arr);
        {
        Box* e = (Box*)(arr + 56);
        Stdio.printf("T2 array %u", countOf(arr));
        }
    Stdio.printf(" %u\n", countOf(arr));

#if !ARCH_6502
    // T6: the runtime's entry points, on a second box.
    Box* c = new Box();
    u8* cin = (u8*)c + 40;
    _xtc_fwd_init((pointer)cin, (pointer)c);
    Stdio.printf("T6 %u", countOf((u8*)c));
    _xtc_retain_fwd((pointer)cin);
    Stdio.printf(" %u", countOf((u8*)c));
    _xtc_release_fwd((pointer)cin);
    Stdio.printf(" %u\n", countOf((u8*)c));
#endif

    // T4 (set up here): a weak slot naming deep; T3: hand the box's only
    // reference to deep, drop b's own, then drop deep's.
    weak:Box* w = (Box*)deep;
    Box* keep = (Box*)deep;
    b = nil;
    Stdio.printf("T3 alive %u freed %u\n", countOf(base), freed);
    keep = nil;
    Stdio.printf("T3 freed %u\n", freed);
    Stdio.printf("T4 %u\n", w == nil ? (u32)1 : (u32)0);
    return 0;
    }
