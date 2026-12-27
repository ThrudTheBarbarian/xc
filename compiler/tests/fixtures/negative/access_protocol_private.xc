// A protocol requirement is public: implementing it as private is refused (#943).
// xtc: error "'Impl.go' implements protocol 'Runner' and must be public, not private"
#import "Stdio.xc"

protocol Runner { u32 go(void); }
class Impl <Runner> { private u32 go(void) { return (u32)1; } }

i32 main(void) { Impl* i = new Impl(); return 0; }
