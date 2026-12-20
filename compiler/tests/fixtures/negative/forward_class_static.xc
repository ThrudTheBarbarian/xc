// A static call on a class only `class X;` declares (#1755).
// xtc: error "'Zork' is declared but not defined here"
class Zork;
i32 main(void) { Zork.make(); return 0; }
