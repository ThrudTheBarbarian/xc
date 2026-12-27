// An override keeps its parent's access or widens it, never narrows it (#943).
// xtc: error "'Sub.m' cannot narrow 'Base.m' from public to protected"
#import "Stdio.xc"

class Base { u32 m(void) { return (u32)1; } }
class Sub : Base { protected u32 m(void) { return (u32)2; } }

i32 main(void) { Base* b = new Sub(); Stdio.printf("%lu\n", b.m()); return 0; }
