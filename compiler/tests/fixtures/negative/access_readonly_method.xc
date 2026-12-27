// `readonly` is for fields (#943).
// xtc: error "'readonly' is for fields: method 'm' is read-only already"
#import "Stdio.xc"

class C { readonly u32 m(void) { return (u32)1; } }

i32 main(void) { return 0; }
