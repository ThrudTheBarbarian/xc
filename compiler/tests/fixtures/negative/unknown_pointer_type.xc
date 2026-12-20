// An undeclared name before `*` is an unknown type (#1755). It used to become
// `void*` in silence, so a misspelt class name compiled.
// xtc: error "Unknown type 'Gadgte'"
class Gadget { i32 v; }
i32 present(Gadgte* g) { return g == nil ? 0 : 1; }
i32 main(void) { return present(nil); }
