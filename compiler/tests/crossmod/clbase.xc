// clbase.xc — library A of the class chain: Base, which clkid.xc's library
// subclasses. class-layout.sh builds it again with Base a field larger
// (CL_V2), which moves the fields of every subclass.
#import "Stdio.xc"
class Base
{
    i32 a;
#if CL_V2
    i32 extra;
#endif
    void init(i32 x) { a = x; }
    i32 base(void) { return a; }
}
