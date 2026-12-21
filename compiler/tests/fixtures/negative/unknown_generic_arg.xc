// An undeclared name as a collection's type argument is an unknown type
// (#1787), as before `*` (#1755): it compiled in silence, so a misspelt
// element class lost the element checking a source build gives.
// xtc: error "Unknown type 'Gadgte'"
class Gadget { i32 v; }
i32 count(Map<Gadgte, Object>* m) { return m == nil ? 0 : 1; }
i32 main(void) { return count(nil); }
