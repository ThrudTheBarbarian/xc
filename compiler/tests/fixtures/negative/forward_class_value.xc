// A class only `class X;` declares, named as a value (#1755).
// xtc: error "'Zork' is declared but not defined here"
class Zork;
i32 main(void) { auto x = Zork; return 0; }
