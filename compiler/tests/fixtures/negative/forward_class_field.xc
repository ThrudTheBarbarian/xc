// A field read through a class only `class X;` declares (#1755).
// xtc: error "'Zork' is declared but not defined here"
class Zork;
i32 count(Zork* z) { return z.n; }
i32 main(void) { return count(nil); }
