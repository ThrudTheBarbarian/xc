// A struct whose size passes 4 GB is refused, as an array that large is
// (#1508): its storage was its size mod 2^32, so `tail` and most of `a` lay
// past the end of what the program got.
// xtc: error "struct Big is 4800000008 bytes, past 4 GB; make its large array a pointer"
#import "Stdio.xc"
struct Big { u64 a[600000000]; u32 tail; }
Big g;
i32 main(void)
{
    g.tail = (u32)7;
    Stdio.printf("%u\n", g.tail);
    return 0;
}
