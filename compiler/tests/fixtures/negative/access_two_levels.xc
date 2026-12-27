// A member takes one access level (#943).
// xtc: error "a member takes one access level: 'private' and 'public'"
#import "Stdio.xc"

class C { private public u32 x; }

i32 main(void) { return 0; }
