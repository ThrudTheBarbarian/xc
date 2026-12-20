// Using a class whose file the program did not import names the file (#1755).
// The file name is checked by the probes: the harness reads up to a quote.
// xtc: error "'Coder' is declared but not defined here; #import "
class Coder;
i32 main(void) { Coder* c = nil; c.encodeInt((i32)1, String.withCString("k")); return 0; }
