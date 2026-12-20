// A forward class declaration of a name that is a struct (#1755).
// xtc: error "'Zork' is declared as a class here, and as a struct elsewhere"
class Zork;
struct Zork { i32 a; }
i32 main(void) { return 0; }
