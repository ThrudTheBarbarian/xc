// A local declaration of an undeclared type, `X* y = …;`, parses as a product
// of two names. Its X is reported as an unknown type, since that is what was
// meant (#1787), not as an undefined identifier.
// xtc: error "Unknown type 'Gadgte'"
class Gadget { i32 v; }
i32 main(void) { Gadgte* g = nil; return g == nil ? 0 : 1; }
