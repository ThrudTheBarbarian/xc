// class_array_setup.xc — `new C[n]` sets up every element, not the first
// alone (#1138): each gets its vtable (a virtual call on a later element went
// through a null one), its class id (a checked cast reads it), and the
// instances it holds by value. An array of a class with no set-up stays a
// plain allocation.
#import "Stdio.xc"
class Base : Object { u32 v; u32 who(void) { return (u32)1; } }
class Kid : Base { u32 who(void) { return (u32)2 + v; } }
class Plain : Object { u32 a; u32 b; }
class Inner : Object { u32 x; u32 tag(void) { return (u32)7; } }
class Box : Object { u32 n; Inner part; }
i32 main(void)
    {
    Kid* a = new Kid[4];
    for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
        a[i].v = i * (u32)10;
    u32 s = (u32)0;
    for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
        s = s + a[i].who();
    Stdio.printf("who: %u %u sum %u\n", a[1].who(), a[3].who(), s);
    Base* b = (Base*)&a[2];
    Stdio.printf("through Base: %u\n", b.who());
    Box* bx = new Box[3];
    Stdio.printf("inner: %u %u %u\n", bx[0].part.tag(), bx[1].part.tag(), bx[2].part.tag());
    Plain* p = new Plain[2];
    p[1].b = (u32)5;
    Stdio.printf("plain: %u\n", p[1].b);
    Kid* none = new Kid[0];
    Stdio.printf("empty ok\n");
    return 0;
    }
