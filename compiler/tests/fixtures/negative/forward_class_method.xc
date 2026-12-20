// A method call on a class only `class X;` declares (#1755).
// xtc: error "'Zork' is declared but not defined here"
class Zork;
void poke(Zork* z) { z.go(); }
i32 main(void) { poke(nil); return 0; }
