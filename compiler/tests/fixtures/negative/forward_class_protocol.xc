// A forward class declaration of a name that is a protocol (#1755).
// xtc: error "'Zork' is declared as a class here, and as a protocol elsewhere"
class Zork;
protocol Zork { void go(void); }
i32 main(void) { return 0; }
