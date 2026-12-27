// A private method cannot be overridden: a subclass does not see it (#943).
// xtc: error "'Sub' cannot override 'Base.m' — it is private"
#import "Stdio.xc"

class Base { private u32 m(void) { return (u32)1; } }
class Sub : Base { u32 m(void) { return (u32)2; } }

i32 main(void) { Sub* s = new Sub(); Stdio.printf("%lu\n", s.m()); return 0; }
