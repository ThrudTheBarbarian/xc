// `new` on a class only `class X;` declares (#1755): it has no layout.
// xtc: error "'Zork' is declared but not defined here"
class Zork;
i32 main(void) { Zork* z = new Zork(); return z == nil ? 1 : 0; }
