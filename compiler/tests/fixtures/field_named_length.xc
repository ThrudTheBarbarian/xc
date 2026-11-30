// field_named_length.xc — a class or struct field called `length` (#872).
//
// `.length` on a pointer to a heap array is the element count its header
// carries. A class field named `length`, read through a pointer to the
// instance, took that path too and gave the header's count (a large number)
// instead of the field. The field wins now, inherited or not, and a struct's
// as well; an array's `.length` is still its count.
#import "Stdio.xc"

class Box
    {
    u64 pad;
    u64 length;
    }

class Crate : Box
    {
    u32 extra;
    }

struct Seg { u32 start; u32 length; }

u32 counted(u32 n)
    {
    u16* a = new u16[n];
    return (u32)a.length;
    }

i32 main(void)
    {
    Box* b = new Box();
    b.length = 7;
    Crate* c = new Crate();
    c.length = 9;
    Seg* s = new Seg[2];
    s[0].length = 11;
    Seg* s1 = &s[0];
    u32* fixed = new u32[5];
    Stdio.printf("%d %d %d\n", (i32)b.length, (i32)c.length, (i32)s1.length);
    Stdio.printf("%d %d\n", (i32)fixed.length, (i32)counted((u32)6));
    return 0;
    }
