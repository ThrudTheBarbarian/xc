// StdlibRoot.xc — the root libRuntimeSupport is built from (#278, #566):
// the runtime and the standard library a program takes from it, so that a
// type one file names and another defines (Codable's Coder*) is declared
// when the library is compiled, and its interface spells it by name.
#import "Par.xc"
#import "Foundation.xc"
#import "Coder.xc"
